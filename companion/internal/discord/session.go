package discord

import (
	"fmt"
	"strings"

	"github.com/vebbbbb/addon-discord/companion/internal/event"
)

// maxSessionLines: matches or runs listed in one session post (the totals always count all of them).
const maxSessionLines = 20

func plural(n int, one, many string) string {
	if n == 1 {
		return "1 " + one
	}
	return fmt.Sprintf("%d %s", n, many)
}

// BuildSession is the post of a session (app.sessionKey), oldest event first. One event looks like any post of
// its type; from the second on it is a summary, one line per match or run, and the totals.
func BuildSession(events []event.Event, o Options) Message {
	if len(events) == 1 {
		return Build(&events[0], o)
	}
	if events[0].Type == "dungeon" {
		return buildRuns(events, o)
	}
	return buildMatches(events, o)
}

// sessionBase builds author, search line, time and picture like the newest event's own post, with only the given
// data fields. It names the group only when it was the same one all the time.
func sessionBase(events []event.Event, o Options, fields ...string) Message {
	base := events[len(events)-1]
	data := map[string]string{}
	for _, f := range fields {
		data[f] = base.Get(f)
	}
	data["group"] = base.Get("group")
	for i := range events {
		if events[i].Get("group") != data["group"] {
			delete(data, "group")
			break
		}
	}
	base.Data = data
	return Build(&base, o)
}

// sessionLine is one match or run: its parts, then the events merged into it.
func sessionLine(e *event.Event, parts []string) string {
	line := strings.Join(parts, " · ")
	for _, l := range strings.Split(e.Get("more"), "; ") {
		if l = strings.TrimSpace(l); l != "" {
			line += "\n• " + mdEscape(l)
		}
	}
	return line
}

func sessionLines(lines []string) string {
	if n := len(lines) - maxSessionLines; n > 0 {
		lines = append([]string{fmt.Sprintf("…and %d earlier", n)}, lines[n:]...)
	}
	return strings.Join(lines, "\n")
}

// buildRuns: the same dungeon cleared again and again.
func buildRuns(runs []event.Event, o Options) Message {
	var lines []string
	total, timed, fastest := 0, 0, 0
	for i := range runs {
		r := &runs[i]
		parts := []string{fmt.Sprintf("**Run %d**", i+1)}
		if d := r.Int("duration"); d > 0 {
			parts = append(parts, fmtDuration(d))
			total, timed = total+d, timed+1
			if fastest == 0 || d < fastest {
				fastest = d
			}
		}
		if n := r.Int("bosses"); n > 0 {
			parts = append(parts, plural(n, "boss", "bosses"))
		}
		lines = append(lines, sessionLine(r, parts))
	}
	msg := sessionBase(runs, o, "instance", "encounter", "encounterId")
	em := &msg.Embeds[0]
	em.Title = fmt.Sprintf("%s: %d runs", mdEscape(oneLine(runs[0].Get("instance"))), len(runs))
	em.Description = sessionLines(lines)
	if timed > 0 {
		em.Fields = append(em.Fields,
			EmbedField{Name: "Total time", Value: fmtDuration(total), Inline: true},
			EmbedField{Name: "Average", Value: fmtDuration(total / timed), Inline: true},
			EmbedField{Name: "Fastest", Value: fmtDuration(fastest), Inline: true})
	}
	return Sanitize(msg)
}

// buildMatches: battlegrounds, with the score.
func buildMatches(matches []event.Event, o Options) Message {
	var wins, losses, draws, kb, hk, deaths, honor int
	var factions []string
	reps, seen := map[string]string{}, map[string]bool{}
	var lines []string
	for i := range matches {
		m := &matches[i]
		result := "Draw"
		switch m.Get("result") {
		case "win":
			result = "Win"
			wins++
		case "loss":
			result = "Loss"
			losses++
		default:
			draws++
		}
		kb, hk, deaths, honor = kb+m.Int("kb"), hk+m.Int("hk"), deaths+m.Int("deaths"), honor+m.Int("honor")
		parts := []string{"**" + result + "** " + mdEscape(oneLine(m.Get("bg")))}
		if d := m.Int("duration"); d > 0 {
			parts = append(parts, fmtDuration(d))
		}
		for _, f := range [][2]string{{"kb", "KB"}, {"hk", "HK"}} {
			if v := m.Get(f[0]); v != "" {
				parts = append(parts, mdEscape(v)+" "+f[1])
			}
		}
		if m.Get("deaths") != "" {
			parts = append(parts, plural(m.Int("deaths"), "death", "deaths"))
		}
		lines = append(lines, sessionLine(m, parts))
		if r := bgRep(m.Get("rep")); r != "" { // the newest standing per faction
			f, _, _ := strings.Cut(m.Get("rep"), "~")
			if !seen[f] {
				seen[f] = true
				factions = append(factions, f)
			}
			reps[f] = r
		}
	}

	msg := sessionBase(matches, o, "bg", "result")
	em := &msg.Embeds[0]

	score := []string{plural(wins, "win", "wins"), plural(losses, "loss", "losses")}
	if draws > 0 {
		score = append(score, plural(draws, "draw", "draws"))
	}
	em.Title = fmt.Sprintf("%d battlegrounds: %s", len(matches), strings.Join(score, ", "))
	em.Color = colorNeutral
	if wins > losses {
		em.Color = colorWin
	} else if losses > wins {
		em.Color = colorLoss
	}
	em.Description = sessionLines(lines)

	d := max(deaths, 1)
	em.Fields = []EmbedField{
		{Name: "Killing blows", Value: thousands(kb), Inline: true},
		{Name: "Honorable kills", Value: thousands(hk), Inline: true},
		{Name: "Deaths", Value: thousands(deaths), Inline: true},
		{Name: "K/D", Value: fmt.Sprintf("%.2f", float64(hk)/float64(d)), Inline: true},
		{Name: "Honor", Value: thousands(honor), Inline: true},
	}
	if len(factions) > 0 {
		var rs []string
		for _, f := range factions {
			rs = append(rs, reps[f])
		}
		em.Fields = append(em.Fields, EmbedField{Name: "Reputation", Value: strings.Join(rs, "\n")})
	}
	return Sanitize(msg)
}
