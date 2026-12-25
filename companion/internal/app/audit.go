package app

import (
	"context"

	"github.com/vebbbbb/addon-discord/companion/internal/discord"
	"github.com/vebbbbb/addon-discord/companion/internal/logx"
	"github.com/vebbbbb/addon-discord/companion/internal/watcher"
)

// The loot audit (event type "audit") goes to its own webhook through its own queue: it can never end up
// in the normal feed, and a broken audit webhook never holds up normal posts.

const auditType = "audit"

// auditPoster posts to whatever audit webhook is set at that moment (the tray can change it).
type auditPoster struct{ a *App }

func (p auditPoster) Post(ctx context.Context, msg discord.Message, img []byte) error {
	c := p.a.auditClient()
	if c == nil {
		return &discord.PermanentError{Body: "no audit webhook is set"}
	}
	return c.Post(ctx, msg, img)
}

// auditClient returns the poster for the audit webhook, nil when the audit is not set up.
func (a *App) auditClient() discord.Poster {
	a.setMu.Lock()
	defer a.setMu.Unlock()
	if a.Cfg.AuditWebhookURL == "" {
		return nil
	}
	if a.auditTo == nil { // kept between posts: it knows the webhook's rate limit
		a.auditTo = a.NewPoster(a.Cfg.AuditWebhookURL)
	}
	return a.auditTo
}

// SetAudit switches to another audit webhook ("" = off) and posts what was logged before it was set.
func (a *App) SetAudit(ctx context.Context, url string) {
	a.setMu.Lock()
	a.Cfg.AuditWebhookURL, a.auditTo = url, nil
	a.setMu.Unlock()
	a.Problems.Resolve(ProblemAudit)
	if url == "" {
		return
	}
	a.failed.Clear() // entries the old webhook refused get another chance
	for _, f := range watcher.SavedVarsFiles(a.accountDirs()) {
		a.HandleSavedVars(ctx, f)
	}
	logx.Printf("audit: webhook set")
}
