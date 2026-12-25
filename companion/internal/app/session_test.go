package app

import (
	"context"
	"errors"
	"fmt"
	"image"
	"os"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/vebbbbb/addon-discord/companion/internal/config"
	"github.com/vebbbbb/addon-discord/companion/internal/discord"
	"github.com/vebbbbb/addon-discord/companion/internal/event"
	"github.com/vebbbbb/addon-discord/companion/internal/notify"
	"github.com/vebbbbb/addon-discord/companion/internal/state"
	"github.com/vebbbbb/addon-discord/companion/internal/wowdetect"
)

// channel is a fake Discord channel: messages by ID, and errors to answer with first.
type channel struct {
	mu    sync.Mutex
	order []string
	msgs  map[string]post
	calls []string
	errs  []error
}

func (c *channel) fail(what string) error {
	c.calls = append(c.calls, what)
	if len(c.errs) == 0 {
		return nil
	}
	err := c.errs[0]
	c.errs = c.errs[1:]
	return err
}

func (c *channel) Post(ctx context.Context, m discord.Message, img []byte) error {
	_, err := c.Send(ctx, m, img)
	return err
}

func (c *channel) Send(_ context.Context, m discord.Message, img []byte) (string, error) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if err := c.fail("send"); err != nil {
		return "", err
	}
	id := fmt.Sprint(len(c.order) + 1)
	c.order = append(c.order, id)
	c.msgs[id] = post{m, img, time.Now()}
	return id, nil
}

func (c *channel) Edit(_ context.Context, id string, m discord.Message, img []byte) error {
	c.mu.Lock()
	defer c.mu.Unlock()
	if err := c.fail("edit"); err != nil {
		return err
	}
	if _, ok := c.msgs[id]; !ok {
		return &discord.PermanentError{Status: 404, Body: "Unknown Message"}
	}
	c.msgs[id] = post{m, img, time.Now()}
	return nil
}

func (c *channel) title(id string) string { return c.msgs[id].msg.Embeds[0].Title }

func sessionApp(t *testing.T, e env, ch *channel) *App {
	t.Helper()
	st, err := state.Open(e.dataDir)
	if err != nil {
		t.Fatal(err)
	}
	c, _ := wowdetect.ClientFromDir(e.client)
	s := discord.NewSender(ch)
	s.MinBackoff = time.Millisecond
	return New(config.Defaults(), st, s, notify.New(nil), []wowdetect.Client{c})
}

func match(ts, seq int64, result string) *event.Event {
	return &event.Event{ID: fmt.Sprintf("%d.%d", ts, seq), Type: "bg", TS: ts, Seq: seq, Char: "Cake", ClassID: 11, Level: 60,
		Data: map[string]string{"bg": "Warsong Gulch", "result": result, "duration": "600", "kb": "2", "hk": "10", "deaths": "1", "honor": "100"}}
}

// play sends matches through the real queue and waits until all are done.
func play(t *testing.T, a *App, evs ...*event.Event) {
	t.Helper()
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	go a.Sender.Run(ctx)
	for _, e := range evs {
		a.HandlePayload(event.EncodePayload(e), event.FromBarcode, nil)
	}
	for deadline := time.Now().Add(5 * time.Second); time.Now().Before(deadline); time.Sleep(5 * time.Millisecond) {
		done := true
		for _, e := range evs {
			if _, failed := a.failed.Load(e.Key()); !failed && len(a.State.TakePending(time.Hour*24)) > 0 {
				done = false
			}
		}
		if done {
			return
		}
	}
	t.Fatal("matches not delivered")
}

func TestBGSessionIsOnePostAcrossRestarts(t *testing.T) {
	e, ch := newEnv(t), &channel{msgs: map[string]post{}}
	now := time.Now().Unix()
	a := sessionApp(t, e, ch)
	play(t, a, match(now-6000, 1, "win"))
	if ch.title("1") != "Victory in Warsong Gulch" {
		t.Fatalf("the first match is a normal post: %q", ch.title("1"))
	}
	play(t, a, match(now-5000, 2, "loss"))
	a = sessionApp(t, e, ch) // NAVTOK restarts
	play(t, a, match(now-4000, 3, "win"))
	if len(ch.order) != 1 || ch.title("1") != "3 battlegrounds: 2 wins, 1 loss" {
		t.Fatalf("%d posts, %q", len(ch.order), ch.title("1"))
	}
	if strings.Join(ch.calls, " ") != "send edit edit" {
		t.Fatal(ch.calls)
	}
	// ends 100 s ago but took 10 minutes: the break was 3300 s, still the same session
	play(t, a, match(now-100, 4, "win"))
	if len(ch.order) != 1 {
		t.Fatal("the break counts from the end of a match to the start of the next")
	}
	play(t, a, match(now+3600+600, 5, "loss")) // the next one starts more than an hour later
	if len(ch.order) != 2 || ch.title("2") != "Defeat in Warsong Gulch" || !strings.HasPrefix(ch.title("1"), "4 battle") {
		t.Fatalf("%d posts, %q", len(ch.order), ch.title("2"))
	}
	// a match from before that session, found late, never replaces it
	play(t, a, match(now-90000+1, 6, "win"))
	play(t, a, match(now+3600+1500, 7, "win"))
	if len(ch.order) != 3 || ch.title("2") != "2 battlegrounds: 1 win, 1 loss" {
		t.Fatalf("%d posts, %q", len(ch.order), ch.title("2"))
	}
}

func TestBGSessionDeletedPostAndOffline(t *testing.T) {
	e, ch := newEnv(t), &channel{msgs: map[string]post{}}
	now := time.Now().Unix()
	a := sessionApp(t, e, ch)
	play(t, a, match(now-3000, 1, "win"))
	delete(ch.msgs, "1") // someone deletes the post
	play(t, a, match(now-2000, 2, "win"))
	if len(ch.order) != 2 || ch.title("2") != "2 battlegrounds: 2 wins, 0 losses" {
		t.Fatalf("a new post with the whole session: %v %q", ch.order, ch.title("2"))
	}
	// offline and rate limited: retried as an edit, and no match counts twice
	ch.errs = []error{errors.New("offline"), errors.New("offline"), &discord.RateLimitError{After: time.Millisecond}}
	play(t, a, match(now-1000, 3, "loss"))
	if len(ch.order) != 2 || ch.title("2") != "3 battlegrounds: 2 wins, 1 loss" {
		t.Fatalf("%v %q", ch.order, ch.title("2"))
	}
	// NAVTOK stopped after Discord accepted the edit but before it was recorded: sent again, same post
	if err := a.deliverSession(context.Background(), ch, "Cake|bg", match(now-1000, 3, "loss"), nil, "", image.Rectangle{}); err != nil {
		t.Fatal(err)
	}
	if len(ch.order) != 2 || ch.title("2") != "3 battlegrounds: 2 wins, 1 loss" {
		t.Fatalf("%v %q", ch.order, ch.title("2"))
	}
	// the webhook itself is gone: the failure is reported, not swallowed
	gone := &discord.PermanentError{Status: 404, Body: "Unknown Webhook"}
	ch.errs = []error{gone, gone}
	if err := a.deliverSession(context.Background(), ch, "Cake|bg", match(now-500, 4, "win"), nil, "", image.Rectangle{}); !errors.Is(err, gone) {
		t.Fatal(err)
	}
}

func TestBGSessionPicture(t *testing.T) {
	e, ch := newEnv(t), &channel{msgs: map[string]post{}}
	now := time.Now().Unix()
	a := sessionApp(t, e, ch)
	add := func(m *event.Event) (string, []byte) {
		t.Helper()
		p := screenshotWithEvent(t, e.shots, m)
		jpg, err := a.shotImage(p, [4]int{})
		if err != nil {
			t.Fatal(err)
		}
		if err := a.deliverSession(context.Background(), ch, "Cake|bg", m, jpg, p, image.Rectangle{}); err != nil {
			t.Fatal(err)
		}
		return p, jpg
	}
	shown := func(want []byte, what string) {
		t.Helper()
		got := ch.msgs["1"]
		if string(got.img) != string(want) || (got.msg.Embeds[0].Image != nil) != (len(want) > 0) {
			t.Errorf("%s: wrong picture (%d bytes, want %d)", what, len(got.img), len(want))
		}
	}
	add(match(now-5000, 1, "loss"))
	winPath, win := add(match(now-4000, 2, "win"))
	shown(win, "a win replaces a loss")
	add(match(now-3000, 3, "loss"))
	shown(win, "a loss keeps the last win")
	os.Remove(winPath)
	_, loss := add(match(now-2000, 4, "loss"))
	shown(loss, "the win's file is gone: the newest match")
	ch.errs = []error{&discord.PermanentError{Status: 413}}
	add(match(now-1000, 5, "win"))
	shown(nil, "too large: posted without a picture")
	if ch.title("1") != "5 battlegrounds: 2 wins, 3 losses" || len(ch.order) != 1 {
		t.Fatal(ch.title("1"), ch.order)
	}
}

func dungeonRun(ts, seq int64, instance, boss, id string) *event.Event {
	d := map[string]string{"instance": instance, "encounter": boss, "bosses": "8", "duration": "1200"}
	if id != "" {
		d["encounterId"] = id
	}
	return &event.Event{ID: fmt.Sprintf("%d.%d", ts, seq), Type: "dungeon", TS: ts, Seq: seq, Char: "Cake", ClassID: 11, Level: 20, Data: d}
}

func TestDungeonGrindIsOnePost(t *testing.T) {
	e, ch := newEnv(t), &channel{msgs: map[string]post{}}
	now := time.Now().Unix()
	vc := func(ts, seq int64) *event.Event { return dungeonRun(ts, seq, "Deadmines", "Edwin VanCleef", "2747") }
	a := sessionApp(t, e, ch)
	play(t, a, vc(now-9000, 1))
	if ch.title("1") != "Defeated Edwin VanCleef - Deadmines" {
		t.Fatalf("the first run is a normal post: %q", ch.title("1"))
	}
	play(t, a, vc(now-7500, 2))
	a = sessionApp(t, e, ch) // NAVTOK restarts
	// another dungeon and a battleground in between: posts of their own, and the grind goes on
	play(t, a, dungeonRun(now-6300, 3, "Shadowfang Keep", "Archmage Arugal", "2755"), match(now-5500, 4, "win"))
	play(t, a, vc(now-4000, 5))
	if len(ch.order) != 3 || ch.title("1") != "Deadmines: 3 runs" || ch.title("3") != "Victory in Warsong Gulch" {
		t.Fatalf("%d posts, %q", len(ch.order), ch.title("1"))
	}
	play(t, a, vc(now-4000+3600+1201, 6)) // started more than an hour after the last one
	if len(ch.order) != 4 || ch.title("1") != "Deadmines: 3 runs" || !strings.HasPrefix(ch.title("4"), "Defeated Edwin") {
		t.Fatalf("a long break starts a new post: %d, %q", len(ch.order), ch.title("4"))
	}
}

func TestDungeonWithoutKnownFinalIsOnePost(t *testing.T) {
	e, ch := newEnv(t), &channel{msgs: map[string]post{}}
	now := time.Now().Unix()
	a := sessionApp(t, e, ch)
	play(t, a, dungeonRun(now-3000, 1, "Blackmaw Hold", "Withermaw", ""))
	play(t, a, dungeonRun(now-1500, 2, "Blackmaw Hold", "Impaan the Imprisoner", "")) // another last boss
	if len(ch.order) != 1 || ch.title("1") != "Blackmaw Hold: 2 runs" {
		t.Fatalf("%d posts, %q", len(ch.order), ch.title("1"))
	}
}

func TestRaidBossesAndTestsAreNeverGrouped(t *testing.T) {
	raid := dungeonRun(1, 1, "Hyjal Summit", "Old Gloomlurker", "3338")
	raid.Data["total"] = "13"
	test := dungeonRun(1, 2, "Deadmines", "Edwin VanCleef", "2747")
	test.Test = true
	for _, e := range []*event.Event{raid, test, {Type: "dungeon", Char: "Cake", Data: map[string]string{"encounter": "X"}}, {Type: "loot", Char: "Cake"}} {
		if k := sessionKey(e); k != "" {
			t.Errorf("%s: %q", e.Type, k)
		}
	}
	if sessionKey(dungeonRun(1, 1, "Nightmare Grove", "Lethon", "3112")) == sessionKey(dungeonRun(1, 2, "Nightmare Grove", "Taerar", "3113")) {
		t.Error("different final bosses of one raid are not repeats")
	}
}

func TestSessionPictureIsTheNewest(t *testing.T) {
	now := time.Now().Unix()
	vc := func(ts, seq int64) *event.Event { return dungeonRun(ts, seq, "Deadmines", "Edwin VanCleef", "2747") }
	loss := func(ts, seq int64) *event.Event { return match(ts, seq, "loss") }
	for name, mk := range map[string]func(ts, seq int64) *event.Event{"dungeon": vc, "losses": loss} {
		e, ch := newEnv(t), &channel{msgs: map[string]post{}}
		a := sessionApp(t, e, ch)
		add := func(m *event.Event, picture bool) []byte {
			t.Helper()
			var jpg []byte
			p := ""
			if picture {
				p = screenshotWithEvent(t, e.shots, m)
				jpg, _ = a.shotImage(p, [4]int{})
			}
			if err := a.deliverSession(context.Background(), ch, sessionKey(m), m, jpg, p, image.Rectangle{}); err != nil {
				t.Fatal(err)
			}
			return jpg
		}
		add(mk(now-5000, 1), true)
		newest := add(mk(now-3500, 2), true)
		if string(ch.msgs["1"].img) != string(newest) {
			t.Errorf("%s: the newest picture is shown", name)
		}
		add(mk(now-2000, 3), false)
		if string(ch.msgs["1"].img) != string(newest) || len(newest) == 0 {
			t.Errorf("%s: one without a picture keeps the last one", name)
		}
		add(mk(now-4200, 4), true)
		if string(ch.msgs["1"].img) != string(newest) || len(ch.order) != 1 {
			t.Errorf("%s: an older one found late does not replace it", name)
		}
	}
}
