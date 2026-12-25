// Package botsync uploads each character's professions (the addon's char.profJson, see
// addon/NavtokDiscord/Professions.lua) to the guild Discord bot (bot/), so guild members can ask
// "who can craft X" in Discord. Only characters whose data changed since the last successful
// upload are sent. Nothing is sent when no bot URL is configured.
//
// Network: HTTPS POST to Config.BotURL with "Authorization: Bearer <bot key>". Both come from
// the personal code a guild member gets in Discord ("Connect NAVTOK") and pastes once. The key is never
// logged. This is the only destination besides the webhook and GitHub Releases.
package botsync

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"regexp"
	"strings"
	"time"

	"github.com/vebbbbb/addon-discord/companion/internal/savedvars"
)

// MaxBody caps one upload (a character with every recipe of two professions is ~40 KB).
const MaxBody = 512 << 10

// Character is one character's upload.
type Character struct {
	Key     string          `json:"-"` // "Name-Realm" (SavedVariables key)
	Char    string          `json:"char"`
	Realm   string          `json:"realm"`
	Class   string          `json:"class,omitempty"`
	ClassID int             `json:"classId,omitempty"`
	Data    json.RawMessage `json:"data"` // the addon's profJson, as is
}

// Characters returns every character with profession data in a parsed SavedVariables file.
func Characters(globals map[string]any) []Character {
	db, _ := globals["NavtokDiscordDB"].(*savedvars.Table)
	all := db.Sub("chars")
	if all == nil {
		return nil
	}
	var out []Character
	for key, v := range all.Map {
		c, _ := v.(*savedvars.Table)
		if c == nil {
			continue
		}
		raw, _ := c.Get("profJson").(string)
		if raw == "" || !json.Valid([]byte(raw)) {
			continue
		}
		ch := Character{Key: key, Data: json.RawMessage(raw)}
		ch.Char, _ = c.Get("name").(string)
		ch.Realm, _ = c.Get("realm").(string)
		ch.Class, _ = c.Get("class").(string)
		if f, ok := c.Get("classId").(float64); ok {
			ch.ClassID = int(f)
		}
		if ch.Char == "" {
			ch.Char, _, _ = strings.Cut(key, "-")
		}
		out = append(out, ch)
	}
	return out
}

// Body is the exact JSON that is uploaded for c.
func (c Character) Body() ([]byte, error) { return json.Marshal(c) }

// Hash identifies an upload's content (state.json remembers the last one sent per character).
func Hash(body []byte) string {
	s := sha256.Sum256(body)
	return hex.EncodeToString(s[:])
}

// ValidURL: the bot endpoint must be HTTPS (plain http only to localhost, for tests).
func ValidURL(u string) bool {
	p, err := url.Parse(strings.TrimSpace(u))
	if err != nil || p.Host == "" {
		return false
	}
	if p.Scheme == "https" {
		return true
	}
	h := p.Hostname()
	return p.Scheme == "http" && (h == "127.0.0.1" || h == "localhost")
}

var codeRe = regexp.MustCompile(`^navtok:([a-z0-9.-]+\.[a-z]{2,}(?:/[A-Za-z0-9_-]+)*)/(\d{5,25}\.[A-Za-z0-9_-]{43})$`)

// ParseCode splits a personal code (bot/src/core/member.ts connectCode) into the upload URL and key.
func ParseCode(code string) (u, key string, ok bool) {
	m := codeRe.FindStringSubmatch(strings.Trim(code, "` \t\r\n"))
	if m == nil {
		return "", "", false
	}
	return "https://" + m[1], m[2], true
}

// Client uploads to the bot.
type Client struct {
	URL, Key string
	HTTP     *http.Client
}

// NewClient returns a client with a timeout and no redirects.
func NewClient(u, key string) *Client {
	return &Client{URL: strings.TrimSpace(u), Key: strings.TrimSpace(key), HTTP: &http.Client{
		Timeout:       30 * time.Second,
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
	}}
}

// PermanentError: the bot refused the upload (bad key, bad data); retrying will not help.
type PermanentError struct{ Status int }

func (e *PermanentError) Error() string {
	return fmt.Sprintf("bot: upload refused (HTTP %d)", e.Status)
}

// Upload sends one character. Transport errors never quote the URL.
func (c *Client) Upload(ctx context.Context, body []byte) error {
	if !ValidURL(c.URL) {
		return &PermanentError{Status: 0}
	}
	if len(body) > MaxBody {
		return fmt.Errorf("bot: upload of %d bytes is too large", len(body))
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, c.URL, bytes.NewReader(body))
	if err != nil {
		return err
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Authorization", "Bearer "+c.Key)
	req.Header.Set("User-Agent", "NAVTOK-Discord")
	resp, err := c.HTTP.Do(req)
	if err != nil {
		var ue *url.Error
		if errors.As(err, &ue) {
			return fmt.Errorf("bot: %s: %w", ue.Op, ue.Err)
		}
		return err
	}
	defer resp.Body.Close()
	_, _ = io.Copy(io.Discard, io.LimitReader(resp.Body, 4096))
	switch {
	case resp.StatusCode >= 200 && resp.StatusCode < 300:
		return nil
	case resp.StatusCode == 429 || resp.StatusCode >= 500:
		return fmt.Errorf("bot: HTTP %d", resp.StatusCode)
	default:
		return &PermanentError{Status: resp.StatusCode}
	}
}

// Check asks the bot whether it accepts the key, without changing anything: an empty upload is refused
// as bad data (400) only after the key was accepted.
func (c *Client) Check(ctx context.Context) error {
	err := c.Upload(ctx, []byte("{}"))
	var p *PermanentError
	if errors.As(err, &p) && p.Status == http.StatusBadRequest {
		return nil
	}
	return err
}

// IsPermanent reports a refused upload.
func IsPermanent(err error) bool {
	var p *PermanentError
	return errors.As(err, &p)
}
