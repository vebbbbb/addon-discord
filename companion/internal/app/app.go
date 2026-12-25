// Package app wires the companion together:
//
//	screenshot created ─► wait complete ─► decode barcode ─► claim ─► crop/scale/JPEG ─► queue ─► Discord
//	SavedVariables changed ─► parse ─► unposted events ─► match screenshot ±3 s ─► "(late)" post
//	plan B: live window band ─► decode ─► claim ─► post without screenshot
package app

import (
	"context"
	"errors"
	"fmt"
	"image"
	"net/http"
	"os"
	"path/filepath"
	"runtime/debug"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/vebbbbb/addon-discord/companion/internal/bandcap"
	"github.com/vebbbbb/addon-discord/companion/internal/barcode"
	"github.com/vebbbbb/addon-discord/companion/internal/botsync"
	"github.com/vebbbbb/addon-discord/companion/internal/config"
	"github.com/vebbbbb/addon-discord/companion/internal/discord"
	"github.com/vebbbbb/addon-discord/companion/internal/event"
	"github.com/vebbbbb/addon-discord/companion/internal/imageproc"
	"github.com/vebbbbb/addon-discord/companion/internal/logx"
	"github.com/vebbbbb/addon-discord/companion/internal/matcher"
	"github.com/vebbbbb/addon-discord/companion/internal/notify"
	"github.com/vebbbbb/addon-discord/companion/internal/savedvars"
	"github.com/vebbbbb/addon-discord/companion/internal/state"
	"github.com/vebbbbb/addon-discord/companion/internal/watcher"
	"github.com/vebbbbb/addon-discord/companion/internal/wowdetect"
)

// Problem keys (one notification per problem until resolved).
const (
	ProblemOffline = "offline"
	ProblemWebhook = "webhook"
	ProblemTGA     = "tga"
	ProblemWatch   = "watch"
	ProblemAudit   = "audit"
)

// SVGrace: SavedVariables events newer than this are left to the barcode path for a moment
// (the screenshot of an event that happened right before /reload may still be processing).
var SVGrace = 8 * time.Second

// App is one running companion.
type App struct {
	Cfg      config.Config
	State    *state.Store
	Sender   *discord.Sender
	Audit    *discord.Sender // the loot audit's own queue (audit.go)
	Index    *matcher.Index
	Problems *notify.Problems
	Clients  []wowdetect.Client
	// OnPosted is called after each successful post with a one-line summary (tray).
	OnPosted func(summary string)
	// NewPoster makes the poster for the audit webhook (a DryRun or a fake in tests).
	NewPoster func(url string) discord.Poster

	now   func() time.Time
	svMu  sync.Mutex
	chars sync.Map // char name -> realm (learned from SavedVariables)
	// failed: event keys Discord refused for good. The late path would otherwise find them in
	// SavedVariables again after every /reload and repost (and fail) each time; a restart clears it.
	failed sync.Map
	// addon settings learned from SavedVariables (barcode corner/size for undecodable shots)
	botMu    sync.Mutex
	botHTTP  *http.Client // tests: a client for the local bot server
	setMu    sync.Mutex
	auditTo  discord.Poster
	position string
	blockPx  int
}

// New creates an App. sender may be built with a DryRun poster.
func New(cfg config.Config, st *state.Store, sender *discord.Sender, problems *notify.Problems, clients []wowdetect.Client) *App {
	a := &App{Cfg: cfg, State: st, Sender: sender, Problems: problems, Clients: clients,
		Index: matcher.New(time.Duration(cfg.LateWindowHours+1) * time.Hour), now: time.Now,
		position: "TOPRIGHT", blockPx: barcode.ModulePx}
	a.Index.Used = st.ShotUsed
	a.NewPoster = func(url string) discord.Poster { return discord.NewClient(url) }
	a.Audit = discord.NewSender(auditPoster{a})
	return a
}

func (a *App) screenshotDirs() []string {
	var out []string
	for _, c := range a.Clients {
		out = append(out, c.ScreenshotsDir())
	}
	return out
}

func (a *App) accountDirs() []string {
	var out []string
	for _, c := range a.Clients {
		out = append(out, c.AccountDir())
	}
	return out
}

// Run starts watchers, the sender and (if enabled) plan B, then blocks until ctx is done.
func (a *App) Run(ctx context.Context) error {
	w, err := watcher.New(watcher.Config{
		ScreenshotDirs: a.screenshotDirs(),
		AccountDirs:    a.accountDirs(),
		OnScreenshot:   func(p string) { a.HandleScreenshot(ctx, p) },
		OnSavedVars:    func(p string) { a.HandleSavedVars(ctx, p) },
		OnTGA: func(p string) {
			a.Problems.Report(ProblemTGA, "WoW saves screenshots as TGA. NAVTOK needs JPG: type /console screenshotFormat jpg in WoW.")
		},
		OnError: func(err error) { logx.Printf("watch: %v", err) },
		OnLog:   func(s string) { logx.Printf("%s", s) },
	})
	if err != nil {
		a.Problems.Report(ProblemWatch, "NAVTOK cannot watch the WoW folders: "+err.Error())
		return err
	}
	go a.Sender.Run(ctx)
	go a.Audit.Run(ctx)
	// posts that were queued when NAVTOK stopped (crash, shutdown, update) go out first
	a.resumePending()
	go w.Run(ctx)
	if a.Cfg.PlanBBandCapture {
		go func() {
			logx.Printf("plan B: band capture enabled (corner %s)", a.Cfg.BandCorner)
			if err := bandcap.Run(ctx, a.Cfg.BandCorner, 100*time.Millisecond, func(p []byte) { a.HandlePayload(p, event.FromBand, nil) }); err != nil {
				logx.Printf("plan B: %v", err)
			}
		}()
	}
	// catch up: screenshots and SavedVariables written while NAVTOK was not running
	a.Index.Scan(a.screenshotDirs(), a.now().Add(-time.Duration(a.Cfg.LateWindowHours)*time.Hour), watcher.IsScreenshot)
	for _, f := range watcher.SavedVarsFiles(a.accountDirs()) {
		a.HandleSavedVars(ctx, f)
	}
	logx.Printf("watching %d client(s): %s", len(a.Clients), strings.Join(a.screenshotDirs(), ", "))
	<-ctx.Done()
	return nil
}

func (a *App) skip(e *event.Event) bool {
	if e.Test && a.Cfg.SkipTestEvents {
		return true
	}
	if e.Type == auditType && a.auditClient() == nil {
		return true // not claimed: posted when an audit webhook is set within the late window
	}
	_, failed := a.failed.Load(e.Key())
	return failed
}

func (a *App) enrich(e *event.Event) {
	if e.Realm == "" {
		if r, ok := a.chars.Load(e.Char); ok {
			e.Realm = r.(string)
		}
	}
	if e.Class == "" {
		e.Class = event.ClassToken(e.ClassID)
	}
}

// HandleScreenshot is the real-time path.
func (a *App) HandleScreenshot(ctx context.Context, path string) {
	start := a.now()
	img, err := imageproc.Load(path)
	if err != nil {
		logx.Printf("screenshot %s: %v", filepath.Base(path), err)
		return
	}
	res, err := barcode.Decode(img)
	shotTime := matcher.ShotTime(path, time.Local)
	if err != nil {
		a.Index.Add(path, shotTime, false)
		logx.Printf("screenshot %s: no barcode (%s)", filepath.Base(path), logx.Since(start))
		return
	}
	a.Index.Add(path, shotTime, true)
	a.HandlePayload(res.Payload, event.FromBarcode, &shot{path: path, img: img, rect: res.Rect, start: start})
	// screenshots are big (4K = 25 MB decoded); give the memory back right away so the idle
	// footprint stays small between events
	go debug.FreeOSMemory()
}

type shot struct {
	path  string
	img   image.Image
	rect  image.Rectangle
	start time.Time
}

// HandlePayload posts a decoded barcode payload (screenshot or plan B).
func (a *App) HandlePayload(p []byte, src event.Source, s *shot) {
	e, err := event.ParsePayload(p)
	if err != nil {
		logx.Printf("barcode payload: %v", err)
		return
	}
	e.Source = src
	a.enrich(e)
	if e.Candidate {
		// a dungeon boss kill kept for the summary post that comes when the player leaves
		if s != nil {
			r := s.rect
			c := state.Candidate{Path: s.path, Rect: [4]int{r.Min.X, r.Min.Y, r.Max.X, r.Max.Y}, At: a.now().Unix()}
			if err := a.State.AddCandidate(event.CandidateKey(e.Char, e.Seq), c); err != nil {
				logx.Printf("state: %v", err)
			}
			logx.Printf("kept candidate screenshot %s for %s", filepath.Base(s.path), e.Key())
		}
		return
	}
	if a.skip(e) || !a.State.Claim(e) {
		return
	}
	var jpg []byte
	candPath := ""
	if e.Get("shotSeq") != "" {
		// summary post: use the screenshot of the last boss kill, not the one taken on leaving;
		// a post that waited for the group uses the one taken at the kill
		if jpg, candPath = a.candidateImage(e, nil); jpg != nil {
			s = nil
		}
	}
	if s != nil && e.Type != auditType {
		jpg, _, err = imageproc.Process(s.img, s.rect, a.Cfg.BarcodeRemoval, a.Cfg.MaxImageWidth, a.Cfg.JPEGQuality)
		if err != nil {
			logx.Printf("image %s: %v", filepath.Base(s.path), err)
			jpg = nil
		}
	}
	path := candPath
	var rect image.Rectangle
	start := a.now()
	if s != nil {
		path, rect, start = s.path, s.rect, s.start
	}
	a.enqueue(e, jpg, path, rect, start)
}

// enqueue queues a post and records it in state.json until Discord confirms it, so a crash or
// restart never loses it (resumePending).
func (a *App) enqueue(e *event.Event, jpg []byte, shotPath string, rect image.Rectangle, start time.Time) {
	sender := a.Sender
	if e.Type == auditType { // its own webhook, and never a picture
		sender, jpg = a.Audit, nil
	}
	if e.Type != "test" { // the tray's connection test is not worth resuming
		p := state.Pending{Event: *e, Source: string(e.Source), Late: e.Late, ShotPath: shotPath,
			Rect: [4]int{rect.Min.X, rect.Min.Y, rect.Max.X, rect.Max.Y}}
		if err := a.State.AddPending(p); err != nil {
			logx.Printf("state: %v", err)
		}
	}
	msg := discord.Build(e, discord.Options{WowheadBase: a.Cfg.WowheadBase, HasImage: len(jpg) > 0})
	summary := discord.Summary(e)
	var deliver func(context.Context, discord.Poster) error
	if key := sessionKey(e); key != "" { // one post per session, updated after each match or run
		deliver = func(ctx context.Context, p discord.Poster) error {
			return a.deliverSession(ctx, p, key, e, jpg, shotPath, rect)
		}
	}
	sender.Enqueue(&discord.Job{Event: e, Msg: msg, Image: jpg, Deliver: deliver, Done: func(err error) {
		if err != nil {
			a.State.Release(e)
			_ = a.State.DropPending(e)
			a.failed.Store(e.Key(), true)
			logx.Printf("post %s failed permanently: %v", e.Key(), err)
			var pe *discord.PermanentError
			if errors.As(err, &pe) && (pe.Status == 401 || pe.Status == 403 || pe.Status == 404) {
				if e.Type == auditType {
					a.Problems.Report(ProblemAudit, "The loot audit webhook was rejected (deleted?). Set a new one: tray icon > Loot audit channel.")
					return
				}
				a.Problems.Report(ProblemWebhook, "The Discord webhook was rejected (deleted?). Run NAVTOK.exe --setup to enter a new one.")
			}
			return
		}
		a.Problems.Resolve(ProblemOffline)
		if e.Type == auditType {
			a.Problems.Resolve(ProblemAudit)
		} else {
			a.Problems.Resolve(ProblemWebhook)
		}
		if err := a.State.MarkPosted(e, summary); err != nil {
			logx.Printf("state: %v", err)
		}
		if shotPath != "" {
			_ = a.State.UseShot(shotPath) // this picture is never attached to another post
		}
		logx.Printf("posted %s [%s] %q in %s (event age %ds)", e.Key(), e.Source, summary, logx.Since(start), a.now().Unix()-e.TS)
		if a.Cfg.DeleteScreenshots && shotPath != "" {
			_ = os.Remove(shotPath)
		}
		if a.OnPosted != nil {
			a.OnPosted(summary)
		}
	}})
}

// HandleSavedVars is the safety net: post every logged event that was not posted yet.
func (a *App) HandleSavedVars(ctx context.Context, path string) {
	a.svMu.Lock()
	defer a.svMu.Unlock()
	g, err := savedvars.ParseFile(path)
	if err != nil {
		logx.Printf("savedvars %s: %v", path, err)
		return
	}
	a.learnSettings(g)
	if u, _ := a.bot(); u != "" {
		go a.syncProfessions(ctx, g)
	}
	chars, bad := savedvars.Events(g)
	if bad > 0 {
		logx.Printf("savedvars: %d unreadable event lines", bad)
	}
	now := a.now()
	installed := a.State.InstalledAt()
	oldest := now.Add(-time.Duration(a.Cfg.LateWindowHours) * time.Hour).Unix()
	recheck := false
	var pending, candidates []*event.Event
	for _, c := range chars {
		for _, e := range c.Events {
			if e.Char != "" && e.Realm != "" {
				a.chars.Store(e.Char, e.Realm)
			}
			if e.Candidate {
				candidates = append(candidates, e)
				continue
			}
			if e.TS < installed || e.TS < oldest || a.skip(e) || a.State.Posted(e) {
				continue
			}
			if now.Unix()-e.TS < int64(SVGrace/time.Second) {
				recheck = true
				continue
			}
			pending = append(pending, e)
		}
	}
	if len(pending) > 0 {
		a.Index.Scan(a.screenshotDirs(), time.Unix(pending[0].TS, 0).Add(-time.Minute), watcher.IsScreenshot)
	}
	for _, e := range pending {
		if !a.State.Claim(e) {
			continue
		}
		e.Late = true
		a.enrich(e)
		var jpg []byte
		var shotPath string
		if e.Get("shotSeq") != "" {
			jpg, shotPath = a.candidateImage(e, candidates)
		} else if e.Type != auditType {
			at := e.TS
			if e.Shot > 0 {
				at = e.Shot
			}
			jpg, shotPath = a.lateImage(at, e.ID)
		}
		logx.Printf("late event %s (%s), screenshot: %q", e.Key(), e.Type, filepath.Base(shotPath))
		a.enqueue(e, jpg, shotPath, image.Rectangle{}, now)
	}
	if recheck {
		time.AfterFunc(SVGrace, func() {
			if ctx.Err() == nil {
				a.HandleSavedVars(ctx, path)
			}
		})
	}
}

// bot returns the guild bot's upload URL and key (the tray can change them while NAVTOK runs).
func (a *App) bot() (u, key string) {
	a.setMu.Lock()
	defer a.setMu.Unlock()
	return a.Cfg.BotURL, a.Cfg.BotKey
}

// ConnectBot switches to the guild bot of a personal code and uploads what is shared right away.
func (a *App) ConnectBot(ctx context.Context, u, key string) {
	a.setMu.Lock()
	a.Cfg.BotURL, a.Cfg.BotKey = u, key
	a.setMu.Unlock()
	if err := a.State.ClearProfHashes(); err != nil {
		logx.Printf("state: %v", err)
	}
	for _, f := range watcher.SavedVarsFiles(a.accountDirs()) {
		a.HandleSavedVars(ctx, f)
	}
}

// syncProfessions uploads every character whose profession data changed since the bot last
// accepted it. Transient failures are retried a few times; the next SavedVariables write retries
// again anyway.
func (a *App) syncProfessions(ctx context.Context, g map[string]any) {
	a.botMu.Lock()
	defer a.botMu.Unlock()
	c := botsync.NewClient(a.bot())
	if a.botHTTP != nil {
		c.HTTP = a.botHTTP
	}
	for _, ch := range botsync.Characters(g) {
		body, err := ch.Body()
		if err != nil {
			continue
		}
		h := botsync.Hash(body)
		if a.State.ProfHash(ch.Key) == h {
			continue
		}
		for try, wait := 0, 5*time.Second; ; try, wait = try+1, wait*4 {
			err = c.Upload(ctx, body)
			if err == nil || botsync.IsPermanent(err) || try >= 2 || ctx.Err() != nil {
				break
			}
			select {
			case <-ctx.Done():
				return
			case <-time.After(wait):
			}
		}
		if err != nil {
			logx.Printf("bot: professions of %s not uploaded: %v", ch.Key, err)
			continue
		}
		if err := a.State.SetProfHash(ch.Key, h); err != nil {
			logx.Printf("state: %v", err)
		}
		logx.Printf("bot: professions of %s uploaded (%d bytes)", ch.Key, len(body))
	}
}

// resumePending queues the posts that were not confirmed when NAVTOK last stopped. Their pictures
// are prepared again from the screenshot files (state.json stores paths, not images).
func (a *App) resumePending() {
	list := a.State.TakePending(time.Duration(a.Cfg.LateWindowHours) * time.Hour)
	if len(list) > 0 {
		logx.Printf("resuming %d post(s) queued before NAVTOK stopped", len(list))
	}
	for _, p := range list {
		e := p.Event
		e.Source, e.Late = event.Source(p.Source), p.Late
		if !a.State.Claim(&e) {
			continue
		}
		var jpg []byte
		if p.ShotPath != "" && e.Type != auditType {
			var err error
			if jpg, err = a.shotImage(p.ShotPath, p.Rect); err != nil {
				logx.Printf("queued post %s: screenshot gone (%v), posting without it", e.Key(), err)
			}
		}
		shotPath := p.ShotPath
		if jpg == nil && e.Type != auditType {
			shotPath = ""
		}
		a.enqueue(&e, jpg, shotPath, image.Rect(p.Rect[0], p.Rect[1], p.Rect[2], p.Rect[3]), a.now())
	}
}

// shotImage prepares a screenshot file for posting again (r: its barcode rectangle, zero = unknown).
func (a *App) shotImage(path string, r [4]int) ([]byte, error) {
	img, err := imageproc.Load(path)
	if err != nil {
		return nil, err
	}
	rect := image.Rect(r[0], r[1], r[2], r[3])
	if rect.Empty() {
		if res, derr := barcode.Decode(img); derr == nil {
			rect = res.Rect
		} else {
			rect = a.expectedRect(img.Bounds())
		}
	}
	jpg, _, err := imageproc.Process(img, rect, a.Cfg.BarcodeRemoval, a.Cfg.MaxImageWidth, a.Cfg.JPEGQuality)
	return jpg, err
}

// candidateImage returns the kept screenshot a summary event points to (shotSeq): from
// state.json, or else matched by time from the candidate event in SavedVariables.
func (a *App) candidateImage(e *event.Event, svCandidates []*event.Event) ([]byte, string) {
	seq, err := strconv.ParseInt(e.Get("shotSeq"), 10, 64)
	if err != nil {
		return nil, ""
	}
	if c, ok := a.State.Candidate(event.CandidateKey(e.Char, seq)); ok {
		img, err := imageproc.Load(c.Path)
		if err == nil {
			rect := image.Rect(c.Rect[0], c.Rect[1], c.Rect[2], c.Rect[3])
			if rect.Empty() {
				rect = a.expectedRect(img.Bounds())
			}
			if jpg, _, err := imageproc.Process(img, rect, a.Cfg.BarcodeRemoval, a.Cfg.MaxImageWidth, a.Cfg.JPEGQuality); err == nil {
				return jpg, c.Path
			}
		}
		logx.Printf("candidate screenshot %s: %v", c.Path, err)
	}
	for _, c := range svCandidates {
		if c.Seq == seq && (c.Char == e.Char || strings.HasPrefix(e.Char, c.Char) || strings.HasPrefix(c.Char, e.Char)) {
			at := c.TS
			if c.Shot > 0 {
				at = c.Shot
			}
			return a.lateImage(at, c.ID)
		}
	}
	return nil, ""
}

// lateImage finds and prepares the screenshot taken at `at` for event id (nil when none matches).
func (a *App) lateImage(at int64, id string) ([]byte, string) {
	tol := time.Duration(a.Cfg.MatchToleranceSec) * time.Second
	for tries := 0; tries < 5; tries++ {
		p := a.Index.Find(time.Unix(at, 0), tol)
		if p == "" {
			return nil, ""
		}
		img, err := imageproc.Load(p)
		if err != nil {
			continue
		}
		rect := a.expectedRect(img.Bounds())
		if res, err := barcode.Decode(img); err == nil {
			other, perr := event.ParsePayload(res.Payload)
			if perr == nil && other.ID != id {
				// this screenshot belongs to a different event: never attach it here
				a.Index.Add(p, time.Time{}, true)
				continue
			}
			rect = res.Rect
		}
		jpg, _, err := imageproc.Process(img, rect, a.Cfg.BarcodeRemoval, a.Cfg.MaxImageWidth, a.Cfg.JPEGQuality)
		if err != nil {
			return nil, ""
		}
		return jpg, p
	}
	return nil, ""
}

func (a *App) learnSettings(g map[string]any) {
	s := savedvars.Settings(g)
	if s == nil {
		return
	}
	a.setMu.Lock()
	defer a.setMu.Unlock()
	if p, ok := s.Get("position").(string); ok && p != "" {
		a.position = p
	}
	if b, ok := s.Get("blockSize").(float64); ok && b >= 2 {
		a.blockPx = int(b)
	}
}

// expectedRect is where the (undecodable) barcode should be, from the addon settings.
func (a *App) expectedRect(b image.Rectangle) image.Rectangle {
	a.setMu.Lock()
	pos, px := a.position, a.blockPx
	a.setMu.Unlock()
	w, h := (barcode.Cols+2*barcode.Quiet)*px, (barcode.Rows+2*barcode.Quiet)*px
	x0, y0 := b.Max.X-w, b.Min.Y
	if strings.HasSuffix(pos, "LEFT") {
		x0 = b.Min.X
	}
	if strings.HasPrefix(pos, "BOTTOM") {
		y0 = b.Max.Y - h
	}
	return image.Rect(x0, y0, x0+w, y0+h)
}

// SendTest posts a connection test message (tray "Send test").
func (a *App) SendTest(done func(error)) {
	e := &event.Event{Type: "test", Test: true, Char: "NAVTOK", TS: a.now().Unix(), ID: fmt.Sprintf("test.%d", a.now().UnixNano())}
	msg := discord.Build(e, discord.Options{})
	a.Sender.Enqueue(&discord.Job{Event: e, Msg: msg, Done: done})
}
