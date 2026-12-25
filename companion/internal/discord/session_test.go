package discord

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/vebbbbb/addon-discord/companion/internal/event"
)

func bgMatch(result, rep, group string) event.Event {
	return *ev("bg", map[string]string{"bg": "Alterac Valley", "result": result, "duration": "1080", "kb": "4", "hk": "300",
		"deaths": "1", "honor": "900", "rep": rep, "group": group})
}

func TestBuildSession(t *testing.T) {
	one := []event.Event{bgMatch("win", "", "")}
	a, _ := json.Marshal(BuildSession(one, Options{}))
	b, _ := json.Marshal(Build(&one[0], Options{}))
	if string(a) != string(b) {
		t.Fatal("one match must look like any battleground post")
	}

	ms := []event.Event{bgMatch("win", "Stormpike Guard~7~100~21000", "Cake, Veb"), bgMatch("loss", "Silverwing Sentinels~8", "Cake, Veb"),
		bgMatch("draw", "", "Cake, Veb"), bgMatch("win", "Stormpike Guard~7~8300~21000", "Cake, Veb")}
	ms[1].Data["more"] = "Reached level 60"
	em := BuildSession(ms, Options{HasImage: true}).Embeds[0]
	if em.Title != "4 battlegrounds: 2 wins, 1 loss, 1 draw" || em.Color != colorWin || em.Image == nil || em.Author.Name != "Cake, Veb" {
		t.Fatalf("%+v", em)
	}
	lines := strings.Split(em.Description, "\n")
	if len(lines) != 5 || !strings.HasPrefix(lines[0], "**Win** Alterac Valley · 18") || !strings.HasSuffix(lines[0], "4 KB · 300 HK · 1 death") ||
		lines[2] != "• Reached level 60" {
		t.Fatalf("%q", lines)
	}
	fields := map[string]string{}
	for _, f := range em.Fields {
		fields[f.Name] = f.Value
	}
	if fields["Honorable kills"] != "1,200" || fields["Honor"] != "3,600" || fields["K/D"] != "300.00" ||
		fields["Reputation"] != "Stormpike Guard: **Revered** 8,300 / 21,000\nSilverwing Sentinels: **Exalted**" {
		t.Fatalf("%v", fields)
	}

	ms[3].Data["group"] = "Cake, Kjell" // the group changed: only the poster is named
	if n := BuildSession(ms, Options{}).Embeds[0].Author.Name; strings.Contains(n, "Kjell") || strings.Contains(n, "Veb,") {
		t.Fatalf("author %q", n)
	}

	var many []event.Event
	for range 60 {
		many = append(many, bgMatch("loss", "", ""))
	}
	em = BuildSession(many, Options{}).Embeds[0]
	if em.Title != "60 battlegrounds: 0 wins, 60 losses" || !strings.HasPrefix(em.Description, "…and 40 earlier\n") ||
		strings.Count(em.Description, "**Loss**") != 20 || embedLen(em) > maxEmbedTotal {
		t.Fatalf("%q", em.Description[:200])
	}
}

func TestSendAndEdit(t *testing.T) {
	var got []string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		b, _ := io.ReadAll(r.Body)
		got = append(got, r.Method+" "+r.URL.String()+" "+string(b))
		if r.Method == http.MethodPatch && strings.HasSuffix(r.URL.Path, "/404") {
			w.WriteHeader(404)
			return
		}
		fmt.Fprint(w, `{"id":"123456","content":"x"}`)
	}))
	defer srv.Close()
	c := NewClient(srv.URL + "/api/webhooks/1/x")
	c.anyHost = true
	ctx := context.Background()
	id, err := c.Send(ctx, Message{Content: "a"}, nil)
	if err != nil || id != "123456" {
		t.Fatal(id, err)
	}
	if err := c.Edit(ctx, id, Message{Content: "b"}, nil); err != nil {
		t.Fatal(err)
	}
	if !strings.HasPrefix(got[1], "PATCH /api/webhooks/1/x/messages/123456 ") || !strings.Contains(got[1], `"attachments":[]`) {
		t.Fatalf("no picture must remove the old one: %s", got[1])
	}
	pic := Message{Content: "c", Attachments: []Attachment{{ID: 0, Filename: ImageName}}}
	if err := c.Edit(ctx, id, pic, []byte("JPEGDATA")); err != nil {
		t.Fatal(err)
	}
	if strings.Count(got[2], `"attachments":[{"id":0,"filename":"screenshot.jpg"}]`) != 1 || !strings.Contains(got[2], "JPEGDATA") {
		t.Fatal(got[2])
	}
	if err := c.Edit(ctx, "404", Message{Content: "d"}, nil); !IsPermanent(err) {
		t.Fatal(err)
	}
	if err := c.Edit(ctx, "../x", Message{Content: "e"}, nil); !IsPermanent(err) || len(got) != 4 {
		t.Fatal("a bad ID must never be sent")
	}
}

func TestBuildDungeonRuns(t *testing.T) {
	run := func(d, group string) event.Event {
		return *ev("dungeon", map[string]string{"instance": "Deadmines", "encounter": "Edwin VanCleef", "encounterId": "2747",
			"bosses": "8", "duration": d, "group": group})
	}
	rs := []event.Event{run("1200", "Cake, Veb"), run("600", "Cake, Veb"), run("", "Cake, Veb")}
	rs[1].Data["more"] = "Reached level 20; [Cruel Barb]"
	a, _ := json.Marshal(BuildSession(rs[:1], Options{}))
	b, _ := json.Marshal(Build(&rs[0], Options{}))
	if string(a) != string(b) {
		t.Fatal("one run must look like any dungeon post")
	}
	m := BuildSession(rs, Options{HasImage: true})
	em := m.Embeds[0]
	want := "**Run 1** · 20m 00s · 8 bosses\n**Run 2** · 10m 00s · 8 bosses\n• Reached level 20\n• [Cruel Barb]\n**Run 3** · 8 bosses"
	if em.Title != "Deadmines: 3 runs" || em.Color != colorDungeon || em.Image == nil || em.Author.Name != "Cake, Veb" ||
		m.Content != "-# Cake, Veb · dungeon" || em.Description != want {
		t.Fatalf("%q %+v", m.Content, em)
	}
	got := ""
	for _, f := range em.Fields {
		got += f.Name + "=" + f.Value + ";"
	}
	if got != "Total time=30m 00s;Average=15m 00s;Fastest=10m 00s;" {
		t.Fatal(got)
	}
	rs[2].Data["group"] = "Cake, Kjell"
	if n := BuildSession(rs, Options{}).Embeds[0].Author.Name; strings.Contains(n, "Kjell") {
		t.Fatalf("the group changed: only the poster is named, got %q", n)
	}
	var many []event.Event
	for range 50 {
		many = append(many, run("60", ""))
	}
	if d := BuildSession(many, Options{}).Embeds[0].Description; !strings.HasPrefix(d, "…and 30 earlier\n**Run 31**") || !strings.HasSuffix(d, "**Run 50** · 1m 00s · 8 bosses") {
		t.Fatalf("%q", d)
	}
}
