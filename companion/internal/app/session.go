package app

import (
	"context"
	"errors"
	"image"
	"sort"
	"time"

	"github.com/vebbbbb/addon-discord/companion/internal/discord"
	"github.com/vebbbbb/addon-discord/companion/internal/event"
	"github.com/vebbbbb/addon-discord/companion/internal/logx"
	"github.com/vebbbbb/addon-discord/companion/internal/state"
)

// Playing battlegrounds or grinding one dungeon does not fill the feed: the first match or run of a session is a
// normal post, every later one edits that message (state.json keeps its ID and the events, so a restart
// continues the session).

// SessionGap: a longer break between the end of one match or run and the start of the next one starts a new post.
const SessionGap = time.Hour

// sessionKey names the session an event belongs to; "" = always a post of its own. A character has one
// battleground session, and one per dungeon, so another dungeon in between does not split it.
func sessionKey(e *event.Event) string {
	switch {
	case e.Test:
	case e.Type == "bg":
		return e.Char + "|bg"
	case e.Type == "dungeon" && e.Get("total") == "" && e.Get("instance") != "": // total: raid boss progress
		key := e.Char + "|dungeon|" + e.Get("instance")
		if e.Get("encounterId") != "" { // a known final boss; its name keeps the Nightmare Grove dragons apart
			key += "|" + e.Get("encounter")
		}
		return key
	}
	return ""
}

// addToSession returns the session with e in it; false when e does not belong to it.
func addToSession(s state.Session, e *event.Event) (state.Session, bool) {
	if len(s.Events) == 0 {
		return s, false
	}
	gap := int64(SessionGap / time.Second)
	start := func(m *event.Event) int64 { return m.TS - int64(max(0, m.Int("duration"))) }
	if start(e)-s.LastTS() > gap || start(&s.Events[0])-e.TS > gap {
		return s, false
	}
	for _, m := range s.Events {
		if m.ID == e.ID {
			return s, true // sent before, but NAVTOK stopped before it was recorded
		}
	}
	s.Events = append(s.Events, *e)
	sort.SliceStable(s.Events, func(i, j int) bool { return s.Events[i].TS < s.Events[j].TS })
	return s, true
}

// deliverSession posts an event or edits it into the session's post. It runs in the sender's goroutine, one
// post at a time, and changes state.json only after Discord accepted it, so a retry starts over cleanly.
func (a *App) deliverSession(ctx context.Context, p discord.Poster, key string, e *event.Event, jpg []byte, shotPath string, rect image.Rectangle) error {
	old := a.State.Session(key)
	s, same := addToSession(old, e)
	if !same {
		s = state.Session{Events: []event.Event{*e}}
	}
	// the picture: the newest won battleground, else the newest event that has one
	r, win := [4]int{rect.Min.X, rect.Min.Y, rect.Max.X, rect.Max.Y}, e.Type == "bg" && e.Get("result") == "win"
	keep := jpg == nil || s.ShotWin && !win || s.ShotWin == win && s.Events[len(s.Events)-1].ID != e.ID
	if keep && s.ShotPath != "" && s.ShotPath != shotPath {
		if kept, err := a.shotImage(s.ShotPath, s.Rect); err == nil {
			jpg, shotPath, r, win = kept, s.ShotPath, s.Rect, s.ShotWin
		}
	}
	if jpg == nil {
		shotPath, r, win = "", [4]int{}, false
	}
	s.ShotPath, s.Rect, s.ShotWin = shotPath, r, win

	err := a.sendSession(ctx, p, &s, jpg)
	var pe *discord.PermanentError
	if errors.As(err, &pe) && pe.Status == 413 && jpg != nil { // picture too large: post without it
		s.ShotPath, s.Rect, s.ShotWin = "", [4]int{}, false
		err = a.sendSession(ctx, p, &s, nil)
	}
	if err != nil {
		return err
	}
	// a late event from before the current session is a post of its own and leaves the session alone
	if same || e.TS >= old.LastTS() {
		if err := a.State.SetSession(key, s); err != nil {
			logx.Printf("state: %v", err)
		}
	}
	return nil
}

func (a *App) sendSession(ctx context.Context, p discord.Poster, s *state.Session, jpg []byte) error {
	msg := discord.BuildSession(s.Events, discord.Options{WowheadBase: a.Cfg.WowheadBase, HasImage: len(jpg) > 0})
	ed, ok := p.(discord.Editor)
	if !ok {
		return p.Post(ctx, msg, jpg)
	}
	if s.MessageID != "" {
		err := ed.Edit(ctx, s.MessageID, msg, jpg)
		var pe *discord.PermanentError
		if !errors.As(err, &pe) || pe.Status == 413 {
			return err // done, or worth a retry
		}
		// deleted in Discord, or posted by another webhook: make a new post
		logx.Printf("session post cannot be updated (%v), posting a new one", err)
	}
	id, err := ed.Send(ctx, msg, jpg)
	if err == nil {
		s.MessageID = id
	}
	return err
}
