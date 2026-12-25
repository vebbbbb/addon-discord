package app

import (
	"context"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/vebbbbb/addon-discord/companion/internal/config"
	"github.com/vebbbbb/addon-discord/companion/internal/discord"
	"github.com/vebbbbb/addon-discord/companion/internal/event"
	"github.com/vebbbbb/addon-discord/companion/internal/notify"
	"github.com/vebbbbb/addon-discord/companion/internal/state"
	"github.com/vebbbbb/addon-discord/companion/internal/wowdetect"
)

const auditURL = "https://discord.com/api/webhooks/1/audit"

func auditEvent(ts, seq int64) *event.Event {
	return &event.Event{ID: fmt.Sprintf("%d.%d", ts, seq), Type: "audit", TS: ts, Seq: seq, Char: "Navtok", ClassID: 1, Level: 60,
		Data: map[string]string{"sub": "loot", "mark": "os", "itemId": "5001", "quality": "4", "count": "1",
			"item": "Epic Helm", "to": "Thrall", "place": "Molten Core"}}
}

// auditSV is a SavedVariables file holding e the way Core.lua logs it.
func auditSV(t *testing.T, e *event.Event) string {
	t.Helper()
	b, err := json.Marshal(e)
	if err != nil {
		t.Fatal(err)
	}
	return fmt.Sprintf("NavtokDiscordDB = {\n[\"chars\"] = {\n[\"Navtok-Forever\"] = {\n[\"events\"] = {\n%q,\n},\n},\n},\n}\n", b)
}

// startAudit runs an App with a recorder for the feed and one for the audit webhook.
func startAudit(t *testing.T, e env, url string) (*App, *recorder, *recorder) {
	t.Helper()
	st, err := state.Open(e.dataDir)
	if err != nil {
		t.Fatal(err)
	}
	feed, audit := &recorder{}, &recorder{}
	cfg := config.Defaults()
	cfg.AuditWebhookURL = url
	c, _ := wowdetect.ClientFromDir(e.client)
	a := New(cfg, st, discord.NewSender(feed), notify.New(nil), []wowdetect.Client{c})
	a.NewPoster = func(u string) discord.Poster {
		if u != auditURL {
			t.Errorf("audit poster for %q", u)
		}
		return audit
	}
	ctx, cancel := context.WithCancel(context.Background())
	t.Cleanup(cancel)
	go a.Run(ctx)
	time.Sleep(100 * time.Millisecond)
	return a, feed, audit
}

func TestAuditGoesOnlyToItsOwnWebhookWithoutPicture(t *testing.T) {
	e := newEnv(t)
	_, feed, audit := startAudit(t, e, auditURL)
	screenshotWithEvent(t, e.shots, auditEvent(time.Now().Unix(), 5))
	p := audit.wait(t, 1, 5*time.Second)[0]
	if p.msg.Embeds[0].Title != "[Epic Helm] → Thrall" || len(p.img) != 0 || p.msg.Embeds[0].Image != nil || len(p.msg.Attachments) != 0 {
		t.Fatalf("%q img=%d attachments=%v", p.msg.Embeds[0].Title, len(p.img), p.msg.Attachments)
	}
	time.Sleep(200 * time.Millisecond)
	if feed.count() != 0 {
		t.Fatal("the audit reached the normal feed")
	}
}

// Without an audit webhook nothing is posted anywhere; setting one posts what was logged so far, once.
func TestAuditWaitsForItsWebhook(t *testing.T) {
	old := SVGrace
	SVGrace = 0
	defer func() { SVGrace = old }()
	e := newEnv(t)
	os.WriteFile(filepath.Join(e.dataDir, "state.json"), []byte(fmt.Sprintf(`{"installed_at":%d}`, time.Now().Unix()-3600)), 0o600)
	ev := auditEvent(time.Now().Unix()-20, 6)
	os.WriteFile(filepath.Join(e.sv, "NavtokDiscord.lua"), []byte(auditSV(t, ev)), 0o644)
	a, feed, audit := startAudit(t, e, "")
	screenshotWithEvent(t, e.shots, ev)
	time.Sleep(1500 * time.Millisecond)
	if feed.count()+audit.count() != 0 {
		t.Fatalf("posted without an audit webhook: feed %d, audit %d", feed.count(), audit.count())
	}
	a.SetAudit(context.Background(), auditURL)
	p := audit.wait(t, 1, 5*time.Second)[0]
	if !strings.HasSuffix(p.msg.Embeds[0].Title, "(late)") || len(p.img) != 0 {
		t.Fatalf("%q img=%d", p.msg.Embeds[0].Title, len(p.img))
	}
	a.SetAudit(context.Background(), auditURL)
	time.Sleep(500 * time.Millisecond)
	if audit.count() != 1 || feed.count() != 0 {
		t.Fatalf("audit %d, feed %d", audit.count(), feed.count())
	}
}
