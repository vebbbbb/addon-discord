package discord

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"mime/multipart"
	"net/http"
	"net/textproto"
	"net/url"
	"regexp"
	"strconv"
	"strings"
	"time"
)

var webhookRe = regexp.MustCompile(`^https://(?:(?:canary|ptb)\.)?discord(?:app)?\.com/api(?:/v\d+)?/webhooks/\d+/[\w-]+$`)

// ValidURL checks the shape of a webhook URL: https, discord.com or discordapp.com (also the
// ptb./canary. client hosts), /api/webhooks/<id>/<token>.
func ValidURL(u string) bool { return webhookRe.MatchString(strings.TrimSpace(u)) }

var tokenRe = regexp.MustCompile(`(/api(?:/v\d+)?/webhooks/\d+/)[\w-]+`)

// MaskURL hides the secret part of every webhook URL in s (the token after the ID), so URLs can
// appear in logs and error messages: https://discord.com/api/webhooks/123/***.
func MaskURL(s string) string { return tokenRe.ReplaceAllString(s, "${1}***") }

// redact turns transport errors (which quote the full request URL, token included) into errors
// without the URL.
func redact(err error) error {
	if err == nil {
		return nil
	}
	var ue *url.Error
	if errors.As(err, &ue) {
		return fmt.Errorf("discord: %s webhook: %w", ue.Op, ue.Err)
	}
	return errors.New(MaskURL(err.Error()))
}

// RateLimitError means Discord answered 429; retry after After.
type RateLimitError struct{ After time.Duration }

func (e *RateLimitError) Error() string {
	return fmt.Sprintf("discord: rate limited, retry after %s", e.After)
}

// PermanentError will not get better by retrying (bad webhook, bad payload).
type PermanentError struct {
	Status int
	Body   string
}

func (e *PermanentError) Error() string {
	return fmt.Sprintf("discord: HTTP %d: %s", e.Status, e.Body)
}

// Client posts to one webhook URL. It never talks to any other host.
type Client struct {
	URL  string
	HTTP *http.Client
	// UserAgent is generic on purpose (no user data).
	UserAgent string
	// bucket state from X-RateLimit-* headers
	blockedUntil time.Time
	now          func() time.Time
	sleep        func(context.Context, time.Duration) error
	anyHost      bool // tests only: allow a local test server
}

// NewClient returns a client with sane timeouts.
func NewClient(url string) *Client {
	return &Client{URL: strings.TrimSpace(url), HTTP: &http.Client{Timeout: 30 * time.Second, CheckRedirect: noRedirect},
		UserAgent: "NAVTOK-Discord (https://github.com/vebbbbb/addon-discord, 1.0)", now: time.Now, sleep: sleepCtx}
}

// noRedirect: the webhook is posted to exactly one URL; a redirect is never followed.
func noRedirect(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }

func sleepCtx(ctx context.Context, d time.Duration) error {
	if d <= 0 {
		return nil
	}
	t := time.NewTimer(d)
	defer t.Stop()
	select {
	case <-ctx.Done():
		return ctx.Err()
	case <-t.C:
		return nil
	}
}

// Validate checks that the webhook exists (GET returns the webhook object).
func (c *Client) Validate(ctx context.Context) error {
	if !ValidURL(c.URL) {
		return &PermanentError{Status: 0, Body: "this is not a Discord webhook URL"}
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, c.URL, nil)
	if err != nil {
		return err
	}
	req.Header.Set("User-Agent", c.UserAgent)
	resp, err := c.HTTP.Do(req)
	if err != nil {
		return redact(err)
	}
	defer resp.Body.Close()
	body, _ := io.ReadAll(io.LimitReader(resp.Body, 4096))
	if resp.StatusCode != http.StatusOK {
		return &PermanentError{Status: resp.StatusCode, Body: MaskURL(strings.TrimSpace(string(body)))}
	}
	var w struct {
		ID   string `json:"id"`
		Type int    `json:"type"`
	}
	if json.Unmarshal(body, &w) != nil || w.ID == "" {
		return &PermanentError{Status: resp.StatusCode, Body: "unexpected answer from Discord"}
	}
	return nil
}

// Post sends one message, optionally with a JPEG attachment. It waits out a known exhausted
// rate-limit bucket first. Errors: *RateLimitError, *PermanentError or a transient error.
func (c *Client) Post(ctx context.Context, msg Message, image []byte) error {
	_, err := c.Send(ctx, msg, image)
	return err
}

// Send is Post that also returns the ID of the new message, for Edit.
func (c *Client) Send(ctx context.Context, msg Message, image []byte) (string, error) {
	body, ctype, err := encode(Sanitize(msg), image)
	if err != nil {
		return "", &PermanentError{Body: err.Error()}
	}
	answer, err := c.do(ctx, http.MethodPost, "?wait=true", body, ctype)
	if err != nil {
		return "", err
	}
	var m struct {
		ID string `json:"id"`
	}
	_ = json.Unmarshal(answer, &m) // no ID: the message is posted, it just cannot be edited later
	if !messageIDRe.MatchString(m.ID) {
		return "", nil
	}
	return m.ID, nil
}

var messageIDRe = regexp.MustCompile(`^\d+$`)

// Edit replaces a message this webhook posted, its picture included (no image = no picture).
func (c *Client) Edit(ctx context.Context, id string, msg Message, image []byte) error {
	if !messageIDRe.MatchString(id) {
		return &PermanentError{Body: "not a message ID"}
	}
	msg = Sanitize(msg)
	// "attachments" lists what the message keeps: always sent, or the old picture would stay as well
	keep := msg.Attachments
	if keep == nil {
		keep = []Attachment{}
	}
	body, ctype, err := encode(struct {
		Message
		Attachments []Attachment `json:"attachments"`
	}{msg, keep}, image)
	if err != nil {
		return &PermanentError{Body: err.Error()}
	}
	_, err = c.do(ctx, http.MethodPatch, "/messages/"+id, body, ctype)
	return err
}

// do sends one request to the webhook URL + suffix and returns Discord's answer.
func (c *Client) do(ctx context.Context, method, suffix string, body []byte, ctype string) ([]byte, error) {
	if !c.anyHost && !ValidURL(c.URL) {
		return nil, &PermanentError{Body: "not a Discord webhook URL (https://discord.com/api/webhooks/...)"}
	}
	if wait := c.blockedUntil.Sub(c.now()); wait > 0 {
		if err := c.sleep(ctx, wait); err != nil {
			return nil, err
		}
	}
	req, err := http.NewRequestWithContext(ctx, method, c.URL+suffix, bytes.NewReader(body))
	if err != nil {
		return nil, err
	}
	req.Header.Set("Content-Type", ctype)
	req.Header.Set("User-Agent", c.UserAgent)
	resp, err := c.HTTP.Do(req)
	if err != nil {
		if ctx.Err() != nil {
			return nil, ctx.Err()
		}
		return nil, redact(err) // transient (offline, DNS, timeout); never quote the URL (token)
	}
	defer resp.Body.Close()
	respBody, _ := io.ReadAll(io.LimitReader(resp.Body, 64<<10))
	c.trackBucket(resp.Header)
	switch {
	case resp.StatusCode >= 200 && resp.StatusCode < 300:
		return respBody, nil
	case resp.StatusCode == http.StatusTooManyRequests:
		return nil, &RateLimitError{After: retryAfter(resp.Header, respBody)}
	case resp.StatusCode >= 500:
		return nil, fmt.Errorf("discord: HTTP %d", resp.StatusCode)
	default:
		return nil, &PermanentError{Status: resp.StatusCode, Body: MaskURL(strings.TrimSpace(string(respBody)))}
	}
}

func (c *Client) trackBucket(h http.Header) {
	if h.Get("X-RateLimit-Remaining") != "0" {
		return
	}
	if s, err := strconv.ParseFloat(h.Get("X-RateLimit-Reset-After"), 64); err == nil {
		c.blockedUntil = c.now().Add(time.Duration(s * float64(time.Second)))
	}
}

func retryAfter(h http.Header, body []byte) time.Duration {
	var b struct {
		RetryAfter float64 `json:"retry_after"`
	}
	if json.Unmarshal(body, &b) == nil && b.RetryAfter > 0 {
		return time.Duration(b.RetryAfter*float64(time.Second)) + 50*time.Millisecond
	}
	if s, err := strconv.ParseFloat(h.Get("Retry-After"), 64); err == nil && s > 0 {
		return time.Duration(s * float64(time.Second))
	}
	return 2 * time.Second
}

func encode(msg any, image []byte) ([]byte, string, error) {
	js, err := json.Marshal(msg)
	if err != nil {
		return nil, "", err
	}
	if len(image) == 0 {
		return js, "application/json", nil
	}
	var buf bytes.Buffer
	w := multipart.NewWriter(&buf)
	h := textproto.MIMEHeader{}
	h.Set("Content-Disposition", `form-data; name="payload_json"`)
	h.Set("Content-Type", "application/json")
	pw, err := w.CreatePart(h)
	if err != nil {
		return nil, "", err
	}
	pw.Write(js)
	h = textproto.MIMEHeader{}
	h.Set("Content-Disposition", fmt.Sprintf(`form-data; name="files[0]"; filename="%s"`, ImageName))
	h.Set("Content-Type", "image/jpeg")
	fw, err := w.CreatePart(h)
	if err != nil {
		return nil, "", err
	}
	fw.Write(image)
	if err := w.Close(); err != nil {
		return nil, "", err
	}
	return buf.Bytes(), w.FormDataContentType(), nil
}

// IsPermanent reports whether err will not go away by retrying.
func IsPermanent(err error) bool {
	var p *PermanentError
	return errors.As(err, &p)
}
