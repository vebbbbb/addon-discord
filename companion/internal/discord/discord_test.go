package discord

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"mime"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"
	"unicode/utf8"

	"github.com/vebbbbb/addon-discord/companion/internal/event"
)

func ev(t string, data map[string]string) *event.Event {
	return &event.Event{Type: t, ID: "1.1", TS: 1764160000, Seq: 1, Char: "Navtok", Realm: "Forever", Class: "MAGE",
		ClassID: 8, Level: 60, Data: data}
}

func TestEmbedsPerType(t *testing.T) {
	o := Options{WowheadBase: "https://www.wowhead.com/classic", HasImage: true}
	cases := []struct {
		e     *event.Event
		title string
		color int
	}{
		{ev("loot", map[string]string{"itemId": "19019", "quality": "5", "count": "1", "item": "Thunderfury"}), "Looted [Thunderfury]", 0xFF8000},
		{ev("loot", map[string]string{"itemId": "1", "quality": "4", "count": "3", "item": "X"}), "Looted [X] x3", 0xA335EE},
		{ev("skill", map[string]string{"skill": "Mining", "rank": "300"}), "Mining skill 300", colorSkill},
		{ev("level", map[string]string{"zone": "Elwynn"}), "Reached level 60!", 0x69CCF0},
		{ev("reputation", map[string]string{"faction": "Stormwind", "standing": "8"}), "Now Exalted with Stormwind", 0xF1C40F},
		{ev("death", map[string]string{"zone": "STV", "subzone": "Booty Bay", "killer": "Pirate"}), "Died in Booty Bay, STV", 0x69CCF0},
		{ev("dungeon", map[string]string{"encounter": "Edwin VanCleef", "instance": "The Deadmines"}), "Defeated Edwin VanCleef - The Deadmines", colorDungeon},
		{ev("bg", map[string]string{"bg": "Warsong Gulch", "result": "win", "kb": "7", "duration": "1234"}), "Victory in Warsong Gulch", colorWin},
		{ev("bg", map[string]string{"bg": "Arathi Basin", "result": "loss"}), "Defeat in Arathi Basin", colorLoss},
		{ev("legacy", map[string]string{"achievementId": "62382", "text": "Explorer", "group": "Adventure"}), "Legacy challenge: Explorer", colorLegacy},
		{ev("rare", map[string]string{"npcId": "522", "classification": "rareelite", "mobLevel": "35", "npc": "Mor'Ladim", "zone": "Duskwood"}), "Killed Mor'Ladim", colorRareElite},
		{ev("rare", map[string]string{"npc": "Kurmokk", "classification": "rare"}), "Killed Kurmokk", colorRare},
	}
	for _, c := range cases {
		m := Build(c.e, o)
		em := m.Embeds[0]
		if em.Title != c.title || em.Color != c.color {
			t.Errorf("%s: title %q color %06x", c.e.Type, em.Title, em.Color)
		}
		if em.Author.Name != "Navtok - Forever (60)" && em.Author.Name != "Navtok - Forever" {
			t.Errorf("author %q", em.Author.Name)
		}
		if em.Image == nil || em.Image.URL != "attachment://screenshot.jpg" || len(m.Attachments) != 1 {
			t.Errorf("%s: image not referenced", c.e.Type)
		}
		if m.AllowedMentions == nil || len(m.AllowedMentions.Parse) != 0 {
			t.Error("mentions must be disabled")
		}
	}
	loot := Build(cases[0].e, o).Embeds[0]
	if loot.URL != "https://www.wowhead.com/classic/item=19019" {
		t.Errorf("wowhead link %q", loot.URL)
	}
	rare := Build(cases[10].e, o).Embeds[0]
	if rare.URL != "https://www.wowhead.com/classic/npc=522" || rare.Description != "Rare Elite, level 35 - Duskwood" {
		t.Errorf("rare %q %q", rare.URL, rare.Description)
	}
	if l := Build(cases[9].e, o).Embeds[0]; l.URL != "https://www.wowhead.com/classic/achievement=62382" || l.Description != "Adventure" {
		t.Errorf("legacy %q %q", l.URL, l.Description)
	}
	bg := Build(cases[7].e, o).Embeds[0]
	if len(bg.Fields) != 2 || bg.Fields[1].Value != "20m 34s" {
		t.Errorf("bg fields %+v", bg.Fields)
	}
}

func TestEmbedFlagsAndNoImage(t *testing.T) {
	e := ev("level", nil)
	e.Test, e.Late = true, true
	m := Build(e, Options{})
	if m.Embeds[0].Title != "[TEST] Reached level 60! (late)" {
		t.Fatal(m.Embeds[0].Title)
	}
	if m.Embeds[0].Image != nil || m.Attachments != nil {
		t.Fatal("no image expected")
	}
	if Summary(e) != "Navtok: [TEST] Reached level 60! (late)" {
		t.Fatal(Summary(e))
	}
}

func TestValidURL(t *testing.T) {
	for _, u := range []string{"https://discord.com/api/webhooks/123/abc-DEF_1", "https://discordapp.com/api/webhooks/1/x", "https://canary.discord.com/api/v10/webhooks/1/x"} {
		if !ValidURL(u) {
			t.Errorf("rejected %s", u)
		}
	}
	for _, u := range []string{"http://discord.com/api/webhooks/1/x", "https://evil.com/api/webhooks/1/x", "https://discord.com/api/webhooks/x/y", ""} {
		if ValidURL(u) {
			t.Errorf("accepted %s", u)
		}
	}
}

func TestPostMultipart(t *testing.T) {
	var got struct {
		payload map[string]any
		file    []byte
		name    string
		query   string
	}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		got.query = r.URL.RawQuery
		_, params, _ := mime.ParseMediaType(r.Header.Get("Content-Type"))
		mr := multipart.NewReader(r.Body, params["boundary"])
		for {
			p, err := mr.NextPart()
			if err != nil {
				break
			}
			b, _ := io.ReadAll(p)
			if p.FormName() == "payload_json" {
				json.Unmarshal(b, &got.payload)
			} else {
				got.file, got.name = b, p.FileName()
			}
		}
		w.WriteHeader(200)
		w.Write([]byte(`{"id":"1"}`))
	}))
	defer srv.Close()
	c := NewClient(srv.URL + "/api/webhooks/1/x")
	c.anyHost = true
	msg := Build(ev("level", nil), Options{HasImage: true})
	if err := c.Post(context.Background(), msg, []byte("JPEGDATA")); err != nil {
		t.Fatal(err)
	}
	if string(got.file) != "JPEGDATA" || got.name != "screenshot.jpg" || got.payload["embeds"] == nil || got.query != "wait=true" {
		t.Fatalf("%+v", got)
	}
}

func TestRateLimitHonoured(t *testing.T) {
	var calls int32
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if atomic.AddInt32(&calls, 1) == 1 {
			w.Header().Set("Retry-After", "5")
			w.WriteHeader(429)
			w.Write([]byte(`{"message":"You are being rate limited.","retry_after":0.25,"global":false}`))
			return
		}
		w.WriteHeader(204)
	}))
	defer srv.Close()
	c := NewClient(srv.URL)
	c.anyHost = true
	err := c.Post(context.Background(), Message{Content: "x"}, nil)
	var rl *RateLimitError
	if !errors.As(err, &rl) || rl.After < 250*time.Millisecond || rl.After > time.Second {
		t.Fatalf("err %v", err)
	}
	var slept []time.Duration
	s := NewSender(c)
	s.sleep = func(_ context.Context, d time.Duration) error { slept = append(slept, d); return nil }
	done := make(chan error, 1)
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	go s.Run(ctx)
	atomic.StoreInt32(&calls, 0)
	s.Enqueue(&Job{Msg: Message{Content: "x"}, Done: func(err error) { done <- err }})
	if err := <-done; err != nil {
		t.Fatal(err)
	}
	if len(slept) != 1 || slept[0] < 250*time.Millisecond {
		t.Fatalf("slept %v", slept)
	}
}

func TestBucketHeadersDelayNextPost(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("X-RateLimit-Remaining", "0")
		w.Header().Set("X-RateLimit-Reset-After", "1.5")
		w.WriteHeader(204)
	}))
	defer srv.Close()
	c := NewClient(srv.URL)
	c.anyHost = true
	var slept time.Duration
	c.sleep = func(_ context.Context, d time.Duration) error { slept = d; return nil }
	c.Post(context.Background(), Message{Content: "a"}, nil)
	c.Post(context.Background(), Message{Content: "b"}, nil)
	if slept < time.Second || slept > 1600*time.Millisecond {
		t.Fatalf("slept %v", slept)
	}
}

type fakePoster struct {
	mu    sync.Mutex
	errs  []error
	posts []Message
}

func (f *fakePoster) Post(_ context.Context, m Message, img []byte) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	if len(f.errs) > 0 {
		e := f.errs[0]
		f.errs = f.errs[1:]
		return e
	}
	f.posts = append(f.posts, m)
	return nil
}

func TestSenderRetriesOfflineThenDelivers(t *testing.T) {
	f := &fakePoster{errs: []error{errors.New("offline"), errors.New("offline"), errors.New("dns")}}
	s := NewSender(f)
	var backoffs []time.Duration
	s.sleep = func(_ context.Context, d time.Duration) error { backoffs = append(backoffs, d); return nil }
	transient := 0
	s.OnTransient = func(error) { transient++ }
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	go s.Run(ctx)
	done := make(chan error, 2)
	s.Enqueue(&Job{Msg: Message{Content: "1"}, Done: func(err error) { done <- err }})
	s.Enqueue(&Job{Msg: Message{Content: "2"}, Done: func(err error) { done <- err }})
	<-done
	<-done
	if len(f.posts) != 2 || f.posts[0].Content != "1" || f.posts[1].Content != "2" {
		t.Fatalf("order %+v", f.posts)
	}
	if transient != 3 || backoffs[0] != 2*time.Second || backoffs[1] != 4*time.Second || backoffs[2] != 8*time.Second {
		t.Fatalf("backoffs %v transient %d", backoffs, transient)
	}
}

func TestSenderPermanentAndTooLarge(t *testing.T) {
	f := &fakePoster{errs: []error{&PermanentError{Status: 413}, &PermanentError{Status: 404, Body: "Unknown Webhook"}}}
	s := NewSender(f)
	s.sleep = func(context.Context, time.Duration) error { return nil }
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	go s.Run(ctx)
	done := make(chan error, 2)
	msg := Build(ev("level", nil), Options{HasImage: true})
	s.Enqueue(&Job{Msg: msg, Image: []byte("big"), Done: func(err error) { done <- err }})
	if err := <-done; !IsPermanent(err) {
		t.Fatalf("want permanent, got %v", err)
	}
	s.Enqueue(&Job{Msg: msg, Done: func(err error) { done <- err }})
	if err := <-done; err != nil {
		t.Fatal(err)
	}
}

func TestDryRun(t *testing.T) {
	var b strings.Builder
	DryRun{W: &b}.Post(context.Background(), Build(ev("level", nil), Options{}), []byte("abc"))
	if !strings.Contains(b.String(), "Reached level 60!") || !strings.Contains(b.String(), "image: 3 bytes") {
		t.Fatal(b.String())
	}
}

func TestValidate(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if strings.HasSuffix(r.URL.Path, "/good") {
			w.Write([]byte(`{"type":1,"id":"123","name":"x"}`))
			return
		}
		w.WriteHeader(404)
		w.Write([]byte(`{"message":"Unknown Webhook","code":10015}`))
	}))
	defer srv.Close()
	c := NewClient("https://discord.com/api/webhooks/1/good")
	c.HTTP = srv.Client()
	c.HTTP.Transport = rewrite{srv.URL}
	if err := c.Validate(context.Background()); err != nil {
		t.Fatal(err)
	}
	c.URL = "https://discord.com/api/webhooks/1/bad"
	if err := c.Validate(context.Background()); !IsPermanent(err) {
		t.Fatal(err)
	}
	c.URL = "https://example.com/x"
	if err := c.Validate(context.Background()); !IsPermanent(err) {
		t.Fatal(err)
	}
}

type rewrite struct{ base string }

func (r rewrite) RoundTrip(req *http.Request) (*http.Response, error) {
	u := r.base + req.URL.Path
	nr, _ := http.NewRequest(req.Method, u, req.Body)
	return http.DefaultTransport.RoundTrip(nr)
}

func TestNewTypesAndSearchTag(t *testing.T) {
	o := Options{WowheadBase: "https://www.wowhead.com/forever"}
	pvp := Build(ev("death", map[string]string{"zone": "Arathi Highlands", "killer": "Gankster", "pvp": "1"}), o)
	if pvp.Embeds[0].Title != "Died in Arathi Highlands (PvP)" || pvp.Embeds[0].Color != colorLoss || pvp.Content != "-# Navtok · death pvp" {
		t.Fatalf("pvp %+v %q", pvp.Embeds[0], pvp.Content)
	}
	mob := Build(ev("death", map[string]string{"zone": "Badlands", "killer": "Crag Coyote"}), o)
	if mob.Embeds[0].Title != "Died in Badlands" || mob.Content != "-# Navtok · death" {
		t.Fatalf("death %+v %q", mob.Embeds[0], mob.Content)
	}
	eq := Build(ev("equip", map[string]string{"itemId": "12640", "quality": "4", "item": "Lionheart Helm"}), o).Embeds[0]
	if eq.Title != "Equipped [Lionheart Helm]" || eq.Color != 0xA335EE || eq.URL != "https://www.wowhead.com/forever/item=12640" {
		t.Fatalf("equip %+v", eq)
	}
	r := Build(ev("recipe", map[string]string{"itemId": "9", "quality": "2", "item": "Recipe: Elixir of Giants", "learned": "Elixir of Giants"}), o).Embeds[0]
	if r.Title != "Learned [Recipe: Elixir of Giants]" || r.Description != "Can now make **Elixir of Giants**" {
		t.Fatalf("recipe %+v", r)
	}
	need := Build(ev("loot", map[string]string{"item": "X", "roll": "need"}), o)
	if need.Content != "-# Navtok · won roll" {
		t.Fatal(need.Content)
	}
}

func TestQuestAndUnlockEmbeds(t *testing.T) {
	o := Options{WowheadBase: "https://www.wowhead.com/forever"}
	cases := []struct {
		data       map[string]string
		typ, title string
		tag        string
	}{
		{map[string]string{"sub": "attunement", "questId": "6502", "quest": "Drakefire Amulet", "itemId": "16309", "quality": "4", "item": "Drakefire Amulet", "extra": "Onyxia's Lair"}, "quest", "Navtok is attuned to Onyxia's Lair!", "quest attunement"},
		{map[string]string{"sub": "tier05", "stage": "2", "extra": "Lightforge Bracers"}, "quest", "Upgraded to Tier 0.5 (stage 2/4)", "quest tier05"},
		{map[string]string{"sub": "tier05", "stage": "4"}, "quest", "Tier 0.5 complete!", "quest tier05"},
		{map[string]string{"sub": "epic", "quest": "Pick One", "item": "Epic Choice", "itemId": "7001", "quality": "4"}, "quest", "Quest reward: [Epic Choice]", "quest epic"},
		{map[string]string{"sub": "dungeon", "quest": "Into the Depths", "item": "Dungeon Blue", "quality": "3", "extra": "Dungeon"}, "quest", "Quest reward: [Dungeon Blue]", "quest dungeon"},
		{map[string]string{"sub": "riding", "skill": "Horse Riding", "rank": "75"}, "unlock", "Learned riding!", "riding"},
		{map[string]string{"sub": "epicriding", "skill": "Horse Riding", "rank": "150"}, "unlock", "Learned epic riding!", "riding epic"},
		{map[string]string{"sub": "dualspec"}, "unlock", "Unlocked Dual Specialization", "dualspec"},
		{map[string]string{"sub": "profspec", "skill": "Goblin Engineer", "extra": "Engineering"}, "unlock", "Navtok became a Goblin Engineer!", "profession spec"},
		{map[string]string{"sub": "profspec", "skill": "Elemental Leatherworker"}, "unlock", "Navtok became an Elemental Leatherworker!", "profession spec"},
		{map[string]string{"sub": "legacy", "rank": "5"}, "unlock", "Navtok reached Legacy level 5!", "legacy level"},
	}
	for _, c := range cases {
		m := Build(ev(c.typ, c.data), o)
		if m.Embeds[0].Title != c.title || m.Content != "-# Navtok · "+c.tag {
			t.Errorf("%v: %q %q", c.data["sub"], m.Embeds[0].Title, m.Content)
		}
	}
	att := Build(ev("quest", cases[0].data), o).Embeds[0]
	if att.URL != "https://www.wowhead.com/forever/item=16309" || att.Color != colorAttune {
		t.Errorf("attunement %+v", att)
	}
}

func TestPvPGroupAndDeathMilestones(t *testing.T) {
	o := Options{}
	r := Build(ev("pvp", map[string]string{"sub": "rank", "rank": "7", "extra": "Knight-Lieutenant"}), o)
	if r.Embeds[0].Title != "Navtok reached Knight-Lieutenant (Rank 7)!" || r.Content != "-# Navtok · pvp rank" {
		t.Fatalf("%q %q", r.Embeds[0].Title, r.Content)
	}
	if h := Build(ev("pvp", map[string]string{"sub": "hk", "count": "1000"}), o).Embeds[0].Title; h != "Navtok reached 1,000 honorable kills!" {
		t.Fatal(h)
	}
	w := Build(ev("pvp", map[string]string{"sub": "worldpvp", "count": "9", "zone": "Hillsbrad Foothills", "duration": "720",
		"group": "Kjell, Rune, Veb", "victims": "Ganker, Shadowpriest"}), o).Embeds[0]
	if w.Title != "Kjell, Rune, Veb: 9 honorable kills" || w.Description != "in Hillsbrad Foothills (12m 00s)\n**Killed:** Ganker, Shadowpriest" {
		t.Fatalf("%q %q", w.Title, w.Description)
	}
	d := Build(ev("death", map[string]string{"zone": "STV", "killer": "Gankster", "pvp": "1", "deathNo": "100", "pvpDeathNo": "50"}), o).Embeds[0]
	if d.Description != "```ansi\nKilled by \x1b[1;31mGankster\x1b[0m\n```\n💀 Death #100!\n⚔️ Death #50 to another player!" {
		t.Fatalf("%q", d.Description)
	}
	g := Build(ev("dungeon", map[string]string{"encounter": "Edwin VanCleef", "instance": "Deadmines", "group": "Veb, Kjell"}), o).Embeds[0]
	if len(g.Fields) != 0 || g.Author.Name != "Veb, Kjell" {
		t.Fatalf("%+v", g.Fields)
	}
}

func TestNeedWinEmbed(t *testing.T) {
	e := ev("loot", map[string]string{"itemId": "2000", "quality": "2", "count": "1", "item": "Green Boots", "roll": "need", "rollValue": "87"})
	em := Build(e, Options{WowheadBase: "https://www.wowhead.com/forever"}).Embeds[0]
	if em.Title != "Won [Green Boots] (Need 87)" || em.Color != 0x1EFF00 || em.URL != "https://www.wowhead.com/forever/item=2000" {
		t.Fatalf("%+v", em)
	}
	e.Data["rollValue"] = ""
	if Build(e, Options{}).Embeds[0].Title != "Won [Green Boots] (Need)" {
		t.Fatal("no roll value")
	}
}

func TestDungeonSummaryEmbed(t *testing.T) {
	e := ev("dungeon", map[string]string{"encounter": "Withermaw", "instance": "Blackmaw Hold", "bosses": "5", "duration": "2040", "shotSeq": "7"})
	em := Build(e, Options{}).Embeds[0]
	if em.Title != "Blackmaw Hold: 5 bosses defeated" || em.Description != "Last: Withermaw" || len(em.Fields) != 2 || em.Fields[0].Value != "34m 00s" {
		t.Fatalf("%+v", em)
	}
}

func TestMergedLegacyPost(t *testing.T) {
	m := Build(ev("legacy", map[string]string{"achievementId": "62019", "text": "Expert Enchanter",
		"group": "Tradeskills: Enchanting", "llvl": "7", "lup": "1"}), Options{})
	em := m.Embeds[0]
	if em.Title != "Legacy challenge: Expert Enchanter" || !strings.HasPrefix(em.Description, "**Legacy level 7** (+1)") {
		t.Fatalf("%q %q", em.Title, em.Description)
	}
	lv := Build(ev("unlock", map[string]string{"sub": "legacy", "rank": "7", "from": "5"}), Options{}).Embeds[0]
	if !strings.HasSuffix(lv.Description, "(+2)") {
		t.Fatal(lv.Description)
	}
	more := Build(ev("level", map[string]string{"zone": "Elwynn", "more": "Mining 225; Won [*Bold*] (Need)"}), Options{}).Embeds[0]
	if !strings.Contains(more.Description, "• Mining 225\n• Won [\\*Bold\\*] (Need)") {
		t.Fatalf("%q", more.Description)
	}
}

func TestSanitizeNoPingsAndLimits(t *testing.T) {
	long := strings.Repeat("Ä", 5000)
	e := ev("loot", map[string]string{"item": "@everyone " + long, "itemId": "1", "quality": "4", "more": strings.Repeat("x; ", 2000)})
	e.Char = "@here\n# Big"
	m := Build(e, Options{})
	if m.AllowedMentions == nil || m.AllowedMentions.Parse == nil || len(m.AllowedMentions.Parse) != 0 {
		t.Fatal("allowed_mentions must be parse: []")
	}
	js, _ := json.Marshal(m)
	if !strings.Contains(string(js), `"allowed_mentions":{"parse":[]}`) {
		t.Fatal(string(js))
	}
	em := m.Embeds[0]
	if utf8.RuneCountInString(em.Title) > 256 || !utf8.ValidString(em.Title) || embedLen(em) > 6000 {
		t.Fatalf("limits: title %d, total %d", utf8.RuneCountInString(em.Title), embedLen(em))
	}
	if strings.Contains(m.Content, "\n") || !strings.HasPrefix(m.Content, "-# @here # Big") {
		t.Fatalf("content %q", m.Content)
	}
	// a message built elsewhere is made safe when sent
	raw := Sanitize(Message{Content: "@everyone"})
	if raw.AllowedMentions == nil {
		t.Fatal("Sanitize must add allowed_mentions")
	}
	if MaskURL("Post \"https://discord.com/api/webhooks/123/abc-DEF_9?wait=true\": EOF") != "Post \"https://discord.com/api/webhooks/123/***?wait=true\": EOF" {
		t.Fatal(MaskURL("https://discord.com/api/webhooks/123/abc-DEF_9"))
	}
}

func TestTransportErrorsNeverContainTheToken(t *testing.T) {
	c := NewClient("https://discord.com/api/webhooks/123/SECRETTOKEN")
	c.HTTP.Transport = failingTransport{}
	err := c.Post(context.Background(), Message{Content: "x"}, nil)
	if err == nil || strings.Contains(err.Error(), "SECRETTOKEN") {
		t.Fatalf("%v", err)
	}
	if c2 := NewClient("https://evil.example/api/webhooks/1/x"); !IsPermanent(c2.Post(context.Background(), Message{}, nil)) {
		t.Fatal("a non-Discord host must be refused")
	}
}

type failingTransport struct{}

func (failingTransport) RoundTrip(*http.Request) (*http.Response, error) {
	return nil, errors.New("dial tcp: no route to host")
}

func TestBGKillDeathRatio(t *testing.T) {
	get := func(data map[string]string) string {
		m := Build(ev("bg", data), Options{})
		for _, em := range m.Embeds {
			for _, f := range em.Fields {
				if f.Name == "K/D" {
					return f.Value
				}
			}
		}
		return ""
	}
	if got := get(map[string]string{"bg": "WSG", "result": "win", "hk": "7", "deaths": "2"}); got != "3.50" {
		t.Errorf("K/D = %q, want 3.50", got)
	}
	if got := get(map[string]string{"bg": "WSG", "result": "loss", "hk": "4", "deaths": "0"}); got != "4.00" {
		t.Errorf("K/D with no deaths = %q, want 4.00", got)
	}
	if got := get(map[string]string{"bg": "WSG", "result": "loss"}); got != "" {
		t.Errorf("K/D without stats = %q, want none", got)
	}
}

func TestBGReputation(t *testing.T) {
	for in, want := range map[string]string{
		"Silverwing Sentinels~6~4200~12000": "Silverwing Sentinels: **Honored** 4,200 / 12,000",
		"The Defilers~8":                    "The Defilers: **Exalted**",
		"The Defilers~5~a~b":                "The Defilers: **Friendly**",
		"":                                  "",
		"The Defilers":                      "",
		"The Defilers~x~1~2":                "",
	} {
		got := ""
		for _, em := range Build(ev("bg", map[string]string{"bg": "WSG", "result": "win", "rep": in}), Options{}).Embeds {
			for _, f := range em.Fields {
				if f.Name == "Reputation" {
					got = f.Value
				}
			}
		}
		if got != want {
			t.Errorf("rep %q = %q, want %q", in, got, want)
		}
	}
}

func TestPvPKillerLine(t *testing.T) {
	m := Build(ev("death", map[string]string{"zone": "Searing Gorge", "killer": "Ramsi", "pvp": "1",
		"killerClass": "DEATHKNIGHT", "killerLevel": "60"}), Options{})
	want := "```ansi\nKilled by \x1b[1;31mRamsi\x1b[0m (Death Knight, 60)\n```"
	if got := m.Embeds[0].Description; got != want {
		t.Fatalf("description %q, want %q", got, want)
	}
	bare := Build(ev("death", map[string]string{"killer": "Ramsi`\x1b[0m", "pvp": "1"}), Options{}).Embeds[0].Description
	if strings.Contains(bare, "`\x1b[0m`") || strings.Count(bare, "```") != 2 || strings.Contains(bare, "(") {
		t.Fatalf("unsafe or wrong without class: %q", bare)
	}
}

func TestDungeonSummaryWithoutInstanceName(t *testing.T) {
	em := Build(ev("dungeon", map[string]string{"encounter": "The Questioner", "bosses": "5", "shotSeq": "3"}), Options{}).Embeds[0]
	if em.Title != "5 bosses defeated" {
		t.Fatalf("title %q", em.Title)
	}
}

func TestGearName(t *testing.T) {
	for in, want := range map[string]string{
		"2.4.WEAPON": "One-Handed Mace", "2.5.2HWEAPON": "Two-Handed Mace", "2.15.WEAPONMAINHAND": "Dagger",
		"4.4.CHEST": "Plate Chest", "4.2.ROBE": "Leather Chest", "4.1.LEGS": "Cloth Legs",
		"4.0.FINGER": "Ring", "4.0.CLOAK": "Back", "4.6.SHIELD": "Shield", "4.0.TRINKET": "Trinket",
		"4.0.HOLDABLE": "Off Hand", "": "item", "junk": "item", "2.99.WEAPON": "item",
	} {
		if got := gearName(in); got != want {
			t.Errorf("gearName(%q) = %q, want %q", in, got, want)
		}
	}
	em := Build(ev("loot", map[string]string{"item": "Alcaz Willcrusher", "quality": "3", "roll": "need", "gear": "2.4.WEAPON"}), Options{}).Embeds[0]
	if em.Description != "Rare One-Handed Mace" {
		t.Fatalf("description %q", em.Description)
	}
}

func TestEquipDescription(t *testing.T) {
	em := Build(ev("equip", map[string]string{"item": "Lionheart Helm", "quality": "4", "slot": "1", "gear": "4.4.HEAD"}), Options{}).Embeds[0]
	if em.Title != "Equipped [Lionheart Helm]" || em.Description != "Epic Plate Head · Bind on Equip" {
		t.Fatalf("%q / %q", em.Title, em.Description)
	}
	em = Build(ev("equip", map[string]string{"item": "X", "quality": "3"}), Options{}).Embeds[0]
	if em.Description != "Rare item · Bind on Equip" {
		t.Fatalf("no gear: %q", em.Description)
	}
}

func TestStatsLine(t *testing.T) {
	em := Build(ev("loot", map[string]string{"item": "Alcaz Willcrusher", "quality": "3", "roll": "need", "gear": "2.4.WEAPON",
		"stats": "DPS45.2,STR12,STA20,ARM180,DODGE1%,CRIT1%,MP54,XX9,BAD"}), Options{}).Embeds[0]
	want := "Rare One-Handed Mace\n**45.2** DPS · **+12** Strength · **+20** Stamina · **180** Armor · **+1%** Dodge · **+1%** Crit · **+4** Mana per 5 sec"
	if em.Description != want {
		t.Fatalf("description %q, want %q", em.Description, want)
	}
	eq := Build(ev("equip", map[string]string{"item": "Lionheart Helm", "quality": "4", "gear": "4.4.HEAD", "stats": "STA30"}), Options{}).Embeds[0]
	if eq.Description != "Epic Plate Head · Bind on Equip\n**+30** Stamina" {
		t.Fatalf("equip %q", eq.Description)
	}
	if got := Build(ev("loot", map[string]string{"item": "X", "quality": "4"}), Options{}).Embeds[0].Description; got != "Epic item" {
		t.Fatalf("no stats: %q", got)
	}
}

func TestGroupPostNamesTheWholeGroup(t *testing.T) {
	m := Build(ev("dungeon", map[string]string{"encounter": "Shade of Eranikus", "instance": "Sunken Temple",
		"group": "Jopindo, Lynøkså, Ma, Veb, Harley"}), Options{})
	if m.Embeds[0].Author.Name != "Jopindo, Lynøkså, Ma, Veb, Harley" {
		t.Fatalf("author %q", m.Embeds[0].Author.Name)
	}
	if m.Content != "-# Jopindo, Lynøkså, Ma, Veb, Harley · dungeon" || len(m.Embeds[0].Fields) != 0 {
		t.Fatalf("content %q fields %v", m.Content, m.Embeds[0].Fields)
	}
	solo := Build(ev("dungeon", map[string]string{"encounter": "X", "group": "Jopindo"}), Options{})
	if solo.Embeds[0].Author.Name == "Jopindo" || len(solo.Embeds[0].Fields) != 1 {
		t.Fatalf("a one-name group keeps the poster header and the Group field: %q %v", solo.Embeds[0].Author.Name, solo.Embeds[0].Fields)
	}
}

func TestBuyPost(t *testing.T) {
	m := Build(ev("buy", map[string]string{"itemId": "228294", "item": "Magician's Cord", "quality": "4", "cost": "3469:100",
		"gear": "4.1.WAIST", "stats": "STA12,INT15"}), Options{WowheadBase: "https://x"})
	em := m.Embeds[0]
	if em.Title != "Bought [Magician's Cord]" || em.URL != "https://x/item=228294" || em.Color != QualityColors[4] {
		t.Fatalf("%+v", em)
	}
	want := "Epic Cloth Waist · 100 Tarnished Undermine Reals\n**+12** Stamina · **+15** Intellect"
	if em.Description != want {
		t.Fatalf("description %q, want %q", em.Description, want)
	}
	if m.Content != "-# Navtok · bought" {
		t.Fatalf("content %q", m.Content)
	}
	one := Build(ev("buy", map[string]string{"item": "X", "quality": "3", "cost": "3469:1", "gear": "4.0.FINGER"}), Options{}).Embeds[0]
	if one.Description != "Rare Ring · 1 Tarnished Undermine Real" {
		t.Fatalf("%q", one.Description)
	}
	pvp := Build(ev("buy", map[string]string{"item": "Knight-Lieutenant's Plate Helm", "quality": "3", "cost": "1792:12500", "gear": "4.4.HEAD"}), Options{}).Embeds[0]
	if pvp.Description != "Rare Plate Head · 12,500 Honor Points" {
		t.Fatalf("pvp %q", pvp.Description)
	}
}

func TestBuySpreeIsOnePost(t *testing.T) {
	em := Build(ev("buy", map[string]string{"itemId": "1", "item": "Magician's Cord", "quality": "3", "gear": "4.1.WAIST", "count": "5",
		"cost": "1792:4000,3469:225", "items": "Cloak of Valor~4.0.CLOAK~4; Band of Rank~4.0.FINGER~3"}), Options{}).Embeds[0]
	if em.Title != "Bought 5 items" || em.Color != QualityColors[4] || em.URL != "" {
		t.Fatalf("%+v", em)
	}
	want := "• **Magician's Cord** · Rare Cloth Waist\n• **Cloak of Valor** · Epic Back\n• **Band of Rank** · Rare Ring\n• +2 more\n" +
		"Paid 4,000 Honor Points · 225 Tarnished Undermine Reals"
	if em.Description != want {
		t.Fatalf("description %q\nwant %q", em.Description, want)
	}
}

func TestBuyGoldAndReputation(t *testing.T) {
	em := Build(ev("buy", map[string]string{"itemId": "5", "item": "Stormpike Insignia", "quality": "4", "cost": "0:123450,1792:3000",
		"gear": "4.0.NECK", "rep": "Stormpike Guard~Revered"}), Options{WowheadBase: "https://x"}).Embeds[0]
	want := "Epic Neck · 12g 34s 50c · 3,000 Honor Points\nReputation reward: **Stormpike Guard** (Revered)"
	if em.Description != want {
		t.Fatalf("description %q\nwant %q", em.Description, want)
	}
	if moneyText(10000) != "1g" || moneyText(0) != "0c" || moneyText(1000000) != "100g" || moneyText(50) != "50c" {
		t.Fatal("moneyText")
	}
}

func TestWeeklyPost(t *testing.T) {
	m := Build(ev("weekly", map[string]string{"itemId": "272001", "item": "Gold Ring", "quality": "2", "value": "1000000",
		"more": "4x Thorium Bar; 2x Black Lotus"}), Options{WowheadBase: "https://x"})
	em := m.Embeds[0]
	if em.Title != "Weekly quest: Gold Ring" || em.URL != "https://x/item=272001" || em.Color != QualityColors[2] {
		t.Fatalf("%+v", em)
	}
	if !strings.HasPrefix(em.Description, "Vendor value **100g**") || !strings.Contains(em.Description, "4x Thorium Bar") {
		t.Fatalf("description %q", em.Description)
	}
	if m.Content != "-# Navtok · weekly" {
		t.Fatalf("content %q", m.Content)
	}
}

func TestMasterLootPost(t *testing.T) {
	m := Build(ev("loot", map[string]string{"itemId": "4100", "item": "Faith Healer's Boots", "quality": "3", "roll": "master",
		"gear": "4.1.FEET"}), Options{})
	if m.Embeds[0].Title != "Received [Faith Healer's Boots] (Master Loot)" || m.Embeds[0].Description != "Rare Cloth Feet" ||
		m.Content != "-# Navtok · master loot" {
		t.Fatalf("%q / %q / %q", m.Embeds[0].Title, m.Embeds[0].Description, m.Content)
	}
}

func TestRaidProgressEmbed(t *testing.T) {
	e := ev("dungeon", map[string]string{"encounterId": "3340", "encounter": "Sylvestris and Stormwraith",
		"instance": "Hyjal Summit", "bosses": "4", "total": "13", "group": "Kjell, Rune, Veb"})
	m := Build(e, Options{})
	em := m.Embeds[0]
	if em.Title != "Defeated Sylvestris and Stormwraith" || em.Description != "**4/13** bosses in Hyjal Summit" {
		t.Fatalf("%q %q", em.Title, em.Description)
	}
	if em.Author.Name != "Kjell, Rune, Veb" || SearchTag(e) != "raid boss" {
		t.Fatalf("author %q tag %q", em.Author.Name, SearchTag(e))
	}
	e.Data["bosses"] = "13"
	e.Data["encounter"] = "The Wild King"
	em = Build(e, Options{}).Embeds[0]
	if em.Title != "Hyjal Summit cleared! (13/13)" || em.Description != "Last boss: **The Wild King**" {
		t.Fatalf("%q %q", em.Title, em.Description)
	}
}

// A final boss post that waited for the group (messaging lockdown) carries shotSeq for its
// screenshot; it must still read as a kill, not as a "bosses defeated" summary.
func TestFinalBossWithShotSeqIsNotASummary(t *testing.T) {
	e := ev("dungeon", map[string]string{"encounterId": "275", "encounter": "Overlord Wyrmthalak",
		"instance": "Lower Blackrock Spire", "bosses": "13", "duration": "5580", "shotSeq": "41"})
	em := Build(e, Options{}).Embeds[0]
	if em.Title != "Defeated Overlord Wyrmthalak - Lower Blackrock Spire" || em.Description != "Cleared!" {
		t.Fatalf("%q %q", em.Title, em.Description)
	}
}

func TestAuditPosts(t *testing.T) {
	m := Build(ev("audit", map[string]string{"sub": "loot", "mark": "de", "itemId": "5001", "quality": "4", "count": "1",
		"item": "Epic Helm", "to": "Thrall", "place": "Molten Core", "boss": "Ragnaros"}), Options{WowheadBase: "https://w"})
	em := m.Embeds[0]
	if em.Title != "[Epic Helm] → Thrall" || !strings.Contains(em.Description, "**Disenchant** · Master loot") ||
		em.URL != "https://w/item=5001" || em.Color != QualityColors[4] || m.Content != "-# Navtok · loot audit disenchant" {
		t.Fatalf("%+v %q", em, m.Content)
	}
	if len(em.Fields) != 2 || em.Fields[0].Value != "Molten Core" || em.Fields[1].Value != "Ragnaros" {
		t.Fatalf("fields %+v", em.Fields)
	}
	// a trade; the received list was shortened (3 items, 1 shown), nobody answered, the player is hidden
	m = Build(ev("audit", map[string]string{"sub": "trade", "item": "Blue Boots", "quality": "3", "gotMoney": "500000",
		"got": "Green Cloth x20", "gotCount": "3", "conf": "no"}), Options{})
	em = m.Embeds[0]
	if em.Title != "[Blue Boots] → unknown player" || !strings.Contains(em.Description, "**Not marked** · Trade") ||
		!strings.Contains(em.Description, "did not confirm") {
		t.Fatalf("%+v", em)
	}
	if len(em.Fields) != 2 || em.Fields[0].Name != "Money received" || em.Fields[1].Value != "Green Cloth x20; and 2 more" {
		t.Fatalf("fields %+v", em.Fields)
	}
}
