// Package state persists which events were posted (state.json) so nothing is posted twice.
package state

import (
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"time"

	"github.com/vebbbbb/addon-discord/companion/internal/config"
	"github.com/vebbbbb/addon-discord/companion/internal/event"
)

// Retention: posted keys older than this are forgotten (must exceed the late window).
const Retention = 30 * 24 * time.Hour

type file struct {
	InstalledAt int64            `json:"installed_at"`
	Posted      map[string]int64 `json:"posted"` // event key -> unix time posted
	LastPost    string           `json:"last_post,omitempty"`
	LastPostAt  int64            `json:"last_post_at,omitempty"`
	AddonHash   string           `json:"addon_hash,omitempty"`
	// Candidates: screenshots of dungeon boss kills kept for a later summary post.
	Candidates map[string]Candidate `json:"candidates,omitempty"`
	// Pending: posts queued but not confirmed by Discord yet. They survive a crash or restart and
	// are queued again at start (the dedupe keys make sure nothing is posted twice).
	Pending map[string]Pending `json:"pending,omitempty"`
	// UsedShots: screenshots already attached to a late post (path -> unix time); never reused.
	UsedShots map[string]int64 `json:"used_shots,omitempty"`
	// ProfUploaded: per character key, the hash of the profession data last accepted by the bot.
	ProfUploaded map[string]string `json:"prof_uploaded,omitempty"`
	// Sessions: the posts that are updated while a character repeats the same thing (app.sessionKey): battlegrounds,
	// or runs of one dungeon.
	Sessions map[string]Session `json:"sessions,omitempty"`
}

// Session is one updating post: its message, the matches or runs in it (oldest first) and its picture.
type Session struct {
	MessageID string        `json:"message_id"`
	Events    []event.Event `json:"events"`
	ShotPath  string        `json:"shot_path,omitempty"`
	Rect      [4]int        `json:"rect,omitempty"`
	ShotWin   bool          `json:"shot_win,omitempty"` // the picture is from a won battleground
}

// LastTS is when the newest match or run ended.
func (s Session) LastTS() int64 {
	if len(s.Events) == 0 {
		return 0
	}
	return s.Events[len(s.Events)-1].TS
}

// Pending is a queued post: the event and where its picture comes from.
type Pending struct {
	Event    event.Event `json:"event"`
	Source   string      `json:"source,omitempty"`
	Late     bool        `json:"late,omitempty"`
	ShotPath string      `json:"shot_path,omitempty"`
	Rect     [4]int      `json:"rect,omitempty"` // barcode rectangle in the screenshot (zero = guess)
	At       int64       `json:"at"`
}

// Candidate is a kept screenshot and where its barcode was.
type Candidate struct {
	Path string `json:"path"`
	Rect [4]int `json:"rect"` // barcode rectangle x0,y0,x1,y1 (zero = unknown)
	At   int64  `json:"at"`
}

// Store is the thread-safe dedupe store. Claim marks an event as in flight (memory only) so the
// barcode path and the SavedVariables path never post the same event concurrently.
type Store struct {
	mu      sync.Mutex
	path    string
	f       file
	claimed map[string]bool
	now     func() time.Time
}

// Open loads (or creates) state.json in dir.
func Open(dir string) (*Store, error) {
	s := &Store{path: filepath.Join(dir, "state.json"), claimed: map[string]bool{}, now: time.Now}
	b, err := os.ReadFile(s.path)
	switch {
	case errors.Is(err, os.ErrNotExist):
	case err != nil:
		return nil, err
	default:
		if err := json.Unmarshal(b, &s.f); err != nil {
			// a corrupt (or, after a power cut, empty) state must not stop the program: keep a copy of it
			// and continue from the previous version when there is one (installed_at, posted, pending)
			_ = os.Rename(s.path, s.path+".corrupt")
			s.f = file{}
			if bak, err := os.ReadFile(s.path + ".bak"); err == nil {
				if err := json.Unmarshal(bak, &s.f); err != nil {
					s.f = file{}
				}
			}
		}
	}
	if s.f.Posted == nil {
		s.f.Posted = map[string]int64{}
	}
	if s.f.InstalledAt == 0 {
		s.f.InstalledAt = s.now().Unix()
		if err := s.saveLocked(); err != nil {
			return nil, err
		}
	}
	return s, nil
}

// InstalledAt is when NAVTOK first ran; older SavedVariables events are never posted.
func (s *Store) InstalledAt() int64 {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.f.InstalledAt
}

// sameChar treats names as equal when one is a prefix of the other (the barcode may carry a
// truncated name in extreme cases).
func sameChar(a, b string) bool {
	return a == b || (a != "" && b != "" && (strings.HasPrefix(a, b) || strings.HasPrefix(b, a)))
}

func (s *Store) knownLocked(e *event.Event) bool {
	if _, ok := s.f.Posted[e.Key()]; ok || s.claimed[e.Key()] {
		return true
	}
	suffix := "|" + e.ID
	for k := range s.f.Posted {
		if strings.HasSuffix(k, suffix) && sameChar(strings.TrimSuffix(k, suffix), e.Char) {
			return true
		}
	}
	for k := range s.claimed {
		if strings.HasSuffix(k, suffix) && sameChar(strings.TrimSuffix(k, suffix), e.Char) {
			return true
		}
	}
	return false
}

// Posted reports whether the event was posted (or is being posted).
func (s *Store) Posted(e *event.Event) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.knownLocked(e)
}

// Claim reserves an event for posting. It returns false if it was posted or is already claimed.
func (s *Store) Claim(e *event.Event) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.knownLocked(e) {
		return false
	}
	s.claimed[e.Key()] = true
	return true
}

// Release gives up a claim without posting (permanent failure: allows a later retry path).
func (s *Store) Release(e *event.Event) {
	s.mu.Lock()
	defer s.mu.Unlock()
	delete(s.claimed, e.Key())
}

// AddPending remembers a queued post until it is confirmed (MarkPosted) or dropped.
func (s *Store) AddPending(p Pending) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.f.Pending == nil {
		s.f.Pending = map[string]Pending{}
	}
	if p.At == 0 {
		p.At = s.now().Unix()
	}
	s.f.Pending[p.Event.Key()] = p
	return s.saveLocked()
}

// DropPending forgets a queued post (permanent failure).
func (s *Store) DropPending(e *event.Event) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, ok := s.f.Pending[e.Key()]; !ok {
		return nil
	}
	delete(s.f.Pending, e.Key())
	return s.saveLocked()
}

// TakePending returns the posts left over from the last run, oldest first, that are not older
// than maxAge, and forgets the rest.
func (s *Store) TakePending(maxAge time.Duration) []Pending {
	s.mu.Lock()
	defer s.mu.Unlock()
	cutoff := s.now().Add(-maxAge).Unix()
	var out []Pending
	for k, p := range s.f.Pending {
		if p.At < cutoff || s.f.Posted[k] != 0 {
			delete(s.f.Pending, k)
			continue
		}
		out = append(out, p)
	}
	sort.Slice(out, func(i, j int) bool {
		if out[i].At != out[j].At {
			return out[i].At < out[j].At
		}
		return out[i].Event.Key() < out[j].Event.Key()
	})
	_ = s.saveLocked()
	return out
}

// UseShot marks a screenshot as attached to a post; ShotUsed reports it.
func (s *Store) UseShot(path string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.f.UsedShots == nil {
		s.f.UsedShots = map[string]int64{}
	}
	now := s.now()
	s.f.UsedShots[strings.ToLower(path)] = now.Unix()
	cutoff := now.Add(-7 * 24 * time.Hour).Unix()
	for k, t := range s.f.UsedShots {
		if t < cutoff {
			delete(s.f.UsedShots, k)
		}
	}
	return s.saveLocked()
}

func (s *Store) ShotUsed(path string) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	_, ok := s.f.UsedShots[strings.ToLower(path)]
	return ok
}

// MarkPosted records a successful post and saves state.json.
func (s *Store) MarkPosted(e *event.Event, summary string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	now := s.now()
	delete(s.claimed, e.Key())
	delete(s.f.Pending, e.Key())
	s.f.Posted[e.Key()] = now.Unix()
	s.f.LastPost, s.f.LastPostAt = summary, now.Unix()
	cutoff := now.Add(-Retention).Unix()
	for k, t := range s.f.Posted {
		if t < cutoff {
			delete(s.f.Posted, k)
		}
	}
	return s.saveLocked()
}

// AddCandidate remembers a candidate screenshot (key from event.CandidateKey).
func (s *Store) AddCandidate(key string, c Candidate) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.f.Candidates == nil {
		s.f.Candidates = map[string]Candidate{}
	}
	s.f.Candidates[key] = c
	cutoff := s.now().Add(-7 * 24 * time.Hour).Unix()
	for k, v := range s.f.Candidates {
		if v.At < cutoff {
			delete(s.f.Candidates, k)
		}
	}
	return s.saveLocked()
}

// Candidate looks up a candidate screenshot.
func (s *Store) Candidate(key string) (Candidate, bool) {
	s.mu.Lock()
	defer s.mu.Unlock()
	c, ok := s.f.Candidates[key]
	return c, ok
}

// LastPost returns the summary and time of the last post.
func (s *Store) LastPost() (string, time.Time) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.f.LastPostAt == 0 {
		return "", time.Time{}
	}
	return s.f.LastPost, time.Unix(s.f.LastPostAt, 0)
}

// AddonHash / SetAddonHash remember which addon build was installed.
func (s *Store) AddonHash() string {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.f.AddonHash
}

func (s *Store) SetAddonHash(h string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.f.AddonHash = h
	return s.saveLocked()
}

// ProfHash / SetProfHash remember what the guild bot already has for a character.
func (s *Store) ProfHash(key string) string {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.f.ProfUploaded[key]
}

// ClearProfHashes forgets them all (connected to a bot that has nothing yet).
func (s *Store) ClearProfHashes() error {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.f.ProfUploaded = nil
	return s.saveLocked()
}

func (s *Store) SetProfHash(key, hash string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.f.ProfUploaded == nil {
		s.f.ProfUploaded = map[string]string{}
	}
	s.f.ProfUploaded[key] = hash
	return s.saveLocked()
}

// Session returns the newest session with that key (a copy; empty when there is none).
func (s *Store) Session(key string) Session {
	s.mu.Lock()
	defer s.mu.Unlock()
	b := s.f.Sessions[key]
	b.Events = append([]event.Event(nil), b.Events...)
	return b
}

// SetSession stores it and forgets the sessions nothing was added to for a week.
func (s *Store) SetSession(key string, b Session) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.f.Sessions == nil {
		s.f.Sessions = map[string]Session{}
	}
	cutoff := s.now().Add(-7 * 24 * time.Hour).Unix()
	for k, v := range s.f.Sessions {
		if v.LastTS() < cutoff {
			delete(s.f.Sessions, k)
		}
	}
	s.f.Sessions[key] = b
	return s.saveLocked()
}

func (s *Store) saveLocked() error {
	b, err := json.MarshalIndent(s.f, "", " ")
	if err != nil {
		return err
	}
	return config.WriteFileAtomic(s.path, b)
}
