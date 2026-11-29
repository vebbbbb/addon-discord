package discord

import (
	"strings"
	"unicode/utf8"
)

// Discord embed limits (https://discord.com/developers/docs/resources/message#embed-object-embed-limits).
const (
	maxTitle       = 256
	maxDescription = 4096
	maxFields      = 25
	maxFieldName   = 256
	maxFieldValue  = 1024
	maxFooter      = 2048
	maxAuthor      = 256
	maxEmbedTotal  = 6000
	maxContent     = 2000
)

// clip shortens s to at most n characters (runes), never splitting a UTF-8 sequence, and marks
// the cut with "…".
func clip(s string, n int) string {
	if utf8.RuneCountInString(s) <= n {
		return s
	}
	r := []rune(s)
	return strings.TrimRightFunc(string(r[:n-1]), func(c rune) bool { return c == '\\' }) + "…"
}

// Sanitize makes any message safe to send: it can never ping anyone (@everyone, @here, roles,
// users: allowed_mentions parse = []) and every text fits Discord's limits, so a long item or
// zone name can never make Discord reject the post.
func Sanitize(m Message) Message {
	m.AllowedMentions = &AllowedMentions{Parse: []string{}}
	m.Content = clip(m.Content, maxContent)
	embeds := make([]Embed, len(m.Embeds))
	for i, e := range m.Embeds {
		e.Title = clip(e.Title, maxTitle)
		e.Description = clip(e.Description, maxDescription)
		if len(e.Fields) > maxFields {
			e.Fields = e.Fields[:maxFields]
		}
		fields := make([]EmbedField, len(e.Fields))
		for j, f := range e.Fields {
			f.Name, f.Value = clip(f.Name, maxFieldName), clip(f.Value, maxFieldValue)
			if f.Name == "" {
				f.Name = "\u200b"
			}
			if f.Value == "" {
				f.Value = "\u200b"
			}
			fields[j] = f
		}
		e.Fields = fields
		if e.Author != nil {
			a := *e.Author
			a.Name = clip(a.Name, maxAuthor)
			e.Author = &a
		}
		if e.Footer != nil {
			f := *e.Footer
			f.Text = clip(f.Text, maxFooter)
			e.Footer = &f
		}
		// the whole embed must stay under 6000 characters: shorten the description last
		if over := embedLen(e) - maxEmbedTotal; over > 0 {
			e.Description = clip(e.Description, max(1, utf8.RuneCountInString(e.Description)-over))
		}
		embeds[i] = e
	}
	m.Embeds = embeds
	return m
}

func embedLen(e Embed) int {
	n := utf8.RuneCountInString(e.Title) + utf8.RuneCountInString(e.Description)
	for _, f := range e.Fields {
		n += utf8.RuneCountInString(f.Name) + utf8.RuneCountInString(f.Value)
	}
	if e.Author != nil {
		n += utf8.RuneCountInString(e.Author.Name)
	}
	if e.Footer != nil {
		n += utf8.RuneCountInString(e.Footer.Text)
	}
	return n
}

// oneLine removes line breaks (a name must not start a new markdown block in content).
func oneLine(s string) string {
	return strings.Join(strings.Fields(s), " ")
}
