// Package discord builds webhook messages and posts them (429-aware, retrying, ordered queue).
package discord

import (
	"fmt"
	"strconv"
	"strings"
	"time"

	"github.com/vebbbbb/addon-discord/companion/internal/event"
)

// Message is the webhook JSON body (payload_json).
type Message struct {
	Username        string           `json:"username,omitempty"`
	Content         string           `json:"content,omitempty"`
	Embeds          []Embed          `json:"embeds,omitempty"`
	AllowedMentions *AllowedMentions `json:"allowed_mentions,omitempty"`
	Attachments     []Attachment     `json:"attachments,omitempty"`
}

// AllowedMentions with an empty Parse list disables @everyone/@here/role pings from game text.
type AllowedMentions struct {
	Parse []string `json:"parse"`
}

type Attachment struct {
	ID       int    `json:"id"`
	Filename string `json:"filename"`
}

type Embed struct {
	Title       string       `json:"title,omitempty"`
	URL         string       `json:"url,omitempty"`
	Description string       `json:"description,omitempty"`
	Color       int          `json:"color,omitempty"`
	Timestamp   string       `json:"timestamp,omitempty"`
	Author      *EmbedAuthor `json:"author,omitempty"`
	Fields      []EmbedField `json:"fields,omitempty"`
	Image       *EmbedImage  `json:"image,omitempty"`
	Footer      *EmbedFooter `json:"footer,omitempty"`
}

type EmbedAuthor struct {
	Name string `json:"name"`
}
type EmbedField struct {
	Name   string `json:"name"`
	Value  string `json:"value"`
	Inline bool   `json:"inline,omitempty"`
}
type EmbedImage struct {
	URL string `json:"url"`
}
type EmbedFooter struct {
	Text string `json:"text"`
}

// ImageName is the attachment file name referenced by the embed.
const ImageName = "screenshot.jpg"

// ClassColors are the classic RAID_CLASS_COLORS.
var ClassColors = map[string]int{
	"WARRIOR": 0xC79C6E, "PALADIN": 0xF58CBA, "HUNTER": 0xABD473, "ROGUE": 0xFFF569,
	"PRIEST": 0xFFFFFF, "DEATHKNIGHT": 0xC41F3B, "SHAMAN": 0x0070DE, "MAGE": 0x69CCF0,
	"WARLOCK": 0x9482C9, "MONK": 0x00FF96, "DRUID": 0xFF7D0A,
}

// QualityColors are the item quality colours (0 poor ... 7 heirloom).
var QualityColors = map[int]int{
	0: 0x9D9D9D, 1: 0xFFFFFF, 2: 0x1EFF00, 3: 0x0070DD, 4: 0xA335EE, 5: 0xFF8000, 6: 0xE6CC80, 7: 0x00CCFF,
}

var qualityNames = map[int]string{4: "Epic", 5: "Legendary", 6: "Artifact", 3: "Rare", 2: "Uncommon"}

// Standings are the reputation labels by standingID.
var Standings = map[int]string{
	1: "Hated", 2: "Hostile", 3: "Unfriendly", 4: "Neutral", 5: "Friendly", 6: "Honored", 7: "Revered", 8: "Exalted",
}

// bgRep renders "faction~standingID~points~of" (points only below Exalted), "" when it is not that.
func bgRep(s string) string {
	p := strings.Split(s, "~")
	if len(p) < 2 || p[0] == "" {
		return ""
	}
	id, _ := strconv.Atoi(p[1])
	label := Standings[id]
	if label == "" {
		return ""
	}
	out := mdEscape(p[0]) + ": **" + label + "**"
	if len(p) == 4 {
		at, err1 := strconv.Atoi(p[2])
		of, err2 := strconv.Atoi(p[3])
		if err1 == nil && err2 == nil && of > 0 {
			out += " " + thousands(at) + " / " + thousands(of)
		}
	}
	return out
}

var standingColors = map[int]int{5: 0x2ECC71, 6: 0x1ABC9C, 7: 0x3498DB, 8: 0xF1C40F}

const (
	colorWin     = 0x2ECC71
	colorLoss    = 0xE74C3C
	colorNeutral = 0x95A5A6
	colorDungeon = 0x9B59B6
	colorSkill   = 0xE67E22
	colorLegacy  = 0xF1C40F
	// rare / rare elite (silver dragon, gold dragon portraits)
	colorRare      = 0xC0C0C0
	colorAttune    = 0xFF6B1A // attunements, epic riding
	colorTier05    = 0xD4AF37
	colorRareElite = 0xE5B53A
)

// Options influence message building.
type Options struct {
	WowheadBase string
	HasImage    bool
}

func classColor(e *event.Event) int {
	if c, ok := ClassColors[e.Class]; ok {
		return c
	}
	return colorNeutral
}

// classDisplay turns a class token (DEATHKNIGHT) into its display name (Death Knight).
func classDisplay(token string) string {
	switch token = strings.ToUpper(token); token {
	case "":
		return ""
	case "DEATHKNIGHT":
		return "Death Knight"
	case "DEMONHUNTER":
		return "Demon Hunter"
	}
	return titleCase(strings.ToLower(token))
}

// ansiClean keeps a name safe inside an ```ansi block: no backticks, escapes or line breaks.
func ansiClean(s string) string {
	return strings.Map(func(r rune) rune {
		if r == '`' || r < 0x20 || r == 0x7f {
			return -1
		}
		return r
	}, s)
}

// pvpKillerLine: "Killed by Name (Class, Level)" with the name in red. Discord only colours text
// inside an ```ansi block (desktop and web; clients without ANSI show the plain text).
func pvpKillerLine(name, class string, level int) string {
	line := "Killed by \x1b[1;31m" + ansiClean(name) + "\x1b[0m"
	var info []string
	if c := classDisplay(class); c != "" {
		info = append(info, ansiClean(c))
	}
	if level > 0 {
		info = append(info, fmt.Sprint(level))
	}
	if len(info) > 0 {
		line += " (" + strings.Join(info, ", ") + ")"
	}
	return "```ansi\n" + line + "\n```"
}

var weaponTypes = map[string]string{
	"0": "One-Handed Axe", "1": "Two-Handed Axe", "2": "Bow", "3": "Gun", "4": "One-Handed Mace",
	"5": "Two-Handed Mace", "6": "Polearm", "7": "One-Handed Sword", "8": "Two-Handed Sword",
	"9": "Warglaive", "10": "Staff", "13": "Fist Weapon", "14": "Weapon", "15": "Dagger",
	"16": "Thrown", "18": "Crossbow", "19": "Wand", "20": "Fishing Pole",
}

var armorTypes = map[string]string{"1": "Cloth", "2": "Leather", "3": "Mail", "4": "Plate"}

var gearSlots = map[string]string{
	"HEAD": "Head", "NECK": "Neck", "SHOULDER": "Shoulders", "BODY": "Shirt", "CHEST": "Chest",
	"ROBE": "Chest", "WAIST": "Waist", "LEGS": "Legs", "FEET": "Feet", "WRIST": "Wrists", "HAND": "Hands",
	"FINGER": "Ring", "TRINKET": "Trinket", "CLOAK": "Back", "HOLDABLE": "Off Hand",
	"WEAPONMAINHAND": "Main Hand", "WEAPONOFFHAND": "Off Hand", "TABARD": "Tabard", "RELIC": "Relic",
}

// gearName turns the barcode's "<classID>.<subclassID>.<SLOT>" into words: "One-Handed Mace",
// "Plate Chest", "Ring", "Shield". Anything unknown gives "item".
func gearName(g string) string {
	parts := strings.Split(g, ".")
	if len(parts) != 3 {
		return "item"
	}
	class, sub, slot := parts[0], parts[1], parts[2]
	switch class {
	case "2": // weapon
		if n, ok := weaponTypes[sub]; ok {
			return n
		}
	case "4": // armor
		if slot == "SHIELD" || sub == "6" {
			return "Shield"
		}
		if slot == "TABARD" || slot == "RELIC" || sub == "5" || sub == "7" || sub == "8" || sub == "9" {
			if s, ok := gearSlots[slot]; ok {
				return s
			}
			return "item"
		}
		s, ok := gearSlots[slot]
		if !ok {
			return "item"
		}
		if a, ok := armorTypes[sub]; ok && (slot != "CLOAK" && slot != "FINGER" && slot != "NECK" && slot != "TRINKET") {
			return a + " " + s
		}
		return s
	}
	return "item"
}

var statNames = map[string]string{
	"STR": "Strength", "AGI": "Agility", "STA": "Stamina", "INT": "Intellect", "SPI": "Spirit",
	"ARM": "Armor", "DPS": "DPS", "DODGE": "Dodge", "PARRY": "Parry", "BLOCK": "Block", "CRIT": "Crit",
	"HIT": "Hit", "SCRIT": "Spell Crit", "SHIT": "Spell Hit", "SP": "Spell Power", "HEAL": "Healing",
	"AP": "Attack Power", "MP5": "Mana per 5 sec", "DEF": "Defense",
}

// statsLine renders the compact list of the barcode ("STR12,STA20,ARM180,DODGE1%") as
// "**+12** Strength · **+20** Stamina · **180** Armor · **+1%** Dodge". Unknown codes and
// malformed values are skipped.
func statsLine(s string) string {
	var out []string
	for _, part := range strings.Split(s, ",") {
		code, name := "", ""
		for k, n := range statNames { // longest known code that starts the entry
			if strings.HasPrefix(part, k) && len(k) > len(code) {
				code, name = k, n
			}
		}
		val := strings.TrimPrefix(part, code)
		if code == "" || val == "" {
			continue
		}
		num := strings.TrimSuffix(val, "%")
		if _, err := strconv.ParseFloat(num, 64); err != nil {
			continue
		}
		switch code {
		case "ARM", "DPS":
			out = append(out, "**"+val+"** "+name)
		default:
			out = append(out, "**+"+val+"** "+name)
		}
	}
	return strings.Join(out, " · ")
}

// currencies a purchase can be paid in (barcode currency id -> singular, plural)
var currencyNames = map[string][2]string{
	"3469": {"Tarnished Undermine Real", "Tarnished Undermine Reals"},
	"1792": {"Honor Point", "Honor Points"},
}

// moneyText formats copper as "12g 50s 3c" (zero parts left out).
func moneyText(copper int) string {
	var out []string
	if g := copper / 10000; g > 0 {
		out = append(out, thousands(g)+"g")
	}
	if sv := copper / 100 % 100; sv > 0 {
		out = append(out, fmt.Sprintf("%ds", sv))
	}
	if c := copper % 100; c > 0 || len(out) == 0 {
		out = append(out, fmt.Sprintf("%dc", c))
	}
	return strings.Join(out, " ")
}

// costText turns the barcode's "0:123400,1792:6000,3469:100" (currency id 0 = money in copper) into
// "12g 34s · 6,000 Honor Points · 100 Tarnished Undermine Reals".
func costText(s string) string {
	var out []string
	for _, part := range strings.Split(s, ",") {
		id, amount, ok := strings.Cut(part, ":")
		n, err := strconv.Atoi(amount)
		if !ok || err != nil || n <= 0 {
			continue
		}
		if id == "0" {
			out = append(out, moneyText(n))
			continue
		}
		name := [2]string{"currency", "currency"}
		if v, known := currencyNames[id]; known {
			name = v
		}
		unit := name[1]
		if n == 1 {
			unit = name[0]
		}
		out = append(out, thousands(n)+" "+unit)
	}
	return strings.Join(out, " · ")
}

// buyEmbed: gear bought with a tracked currency. One item: its title, gear type and stats. A shopping
// spree is one post: every item (the barcode carries as many as fit, "+N more" for the rest) and the
// total paid.
func buyEmbed(e *event.Event, em *Embed, wowhead string) {
	type line struct {
		name, gear string
		quality    int
	}
	lines := []line{{e.Get("item"), e.Get("gear"), e.Int("quality")}}
	for _, x := range strings.Split(e.Get("items"), "; ") {
		p := strings.Split(x, "~")
		if len(p) == 3 {
			q, _ := strconv.Atoi(p[2])
			lines = append(lines, line{p[0], p[1], q})
		}
	}
	total := e.Int("count")
	if total < len(lines) {
		total = len(lines)
	}
	best := 0
	for _, l := range lines {
		best = max(best, l.quality)
	}
	if c, ok := QualityColors[best]; ok {
		em.Color = c
	}
	describe := func(l line) string {
		d := gearName(l.gear)
		if n, ok := qualityNames[l.quality]; ok {
			d = n + " " + d
		}
		return d
	}
	cost := costText(e.Get("cost"))
	if total == 1 {
		em.Title = "Bought [" + lines[0].name + "]"
		desc := describe(lines[0])
		if cost != "" {
			desc += " · " + cost
		}
		em.Description = desc
		if st := statsLine(e.Get("stats")); st != "" {
			em.Description += "\n" + st
		}
		if faction, standing, ok := strings.Cut(e.Get("rep"), "~"); ok && faction != "" {
			em.Description += "\nReputation reward: **" + mdEscape(faction) + "** (" + mdEscape(standing) + ")"
		}
		if id := e.Get("itemId"); id != "" && id != "0" && wowhead != "" {
			em.URL = wowhead + "/item=" + id
		}
		return
	}
	em.Title = fmt.Sprintf("Bought %d items", total)
	var b strings.Builder
	for _, l := range lines {
		b.WriteString("• **" + mdEscape(l.name) + "** · " + describe(l) + "\n")
	}
	if rest := total - len(lines); rest > 0 {
		b.WriteString(fmt.Sprintf("• +%d more\n", rest))
	}
	if cost != "" {
		b.WriteString("Paid " + cost)
	}
	em.Description = strings.TrimSpace(b.String())
}

func titleCase(s string) string {
	if s == "" {
		return s
	}
	return strings.ToUpper(s[:1]) + s[1:]
}

// mdEscape keeps game text from being interpreted as Discord markdown.
// article returns "an" before a vowel sound, else "a".
func article(s string) string {
	if s != "" && strings.ContainsRune("AEIOUaeiou", rune(s[0])) {
		return "an"
	}
	return "a"
}

func mdEscape(s string) string {
	r := strings.NewReplacer(`\`, `\\`, "*", `\*`, "_", `\_`, "~", `\~`, "`", "\\`", "|", `\|`, ">", `\>`)
	return r.Replace(s)
}

func fmtDuration(sec int) string {
	d := time.Duration(sec) * time.Second
	if d >= time.Hour {
		return fmt.Sprintf("%dh %02dm", int(d.Hours()), int(d.Minutes())%60)
	}
	return fmt.Sprintf("%dm %02ds", int(d.Minutes()), int(d.Seconds())%60)
}

// questEmbed fills a quest reward post by sub-type (see Notifiers/Quest.lua).
func questEmbed(e *event.Event, em *Embed, wowhead string) {
	item, quest, extra := e.Get("item"), e.Get("quest"), e.Get("extra")
	itemURL := func() {
		if id := e.Get("itemId"); id != "" && id != "0" && wowhead != "" {
			em.URL = wowhead + "/item=" + id
		} else if q := e.Get("questId"); q != "" && q != "0" && wowhead != "" {
			em.URL = wowhead + "/quest=" + q
		}
	}
	qcolor := func(def int) int {
		if c, ok := QualityColors[e.Int("quality")]; ok && e.Get("item") != "" {
			return c
		}
		return def
	}
	switch e.Get("sub") {
	case "attunement":
		em.Title = e.Char + " is attuned to " + extra + "!"
		em.Description = "Completed **" + mdEscape(quest) + "**"
		em.Color = colorAttune
	case "tier05":
		st := e.Int("stage")
		if st >= 4 {
			em.Title = "Tier 0.5 complete!"
		} else {
			em.Title = fmt.Sprintf("Upgraded to Tier 0.5 (stage %d/4)", st)
		}
		if extra != "" {
			em.Description = mdEscape(extra)
		}
		em.Color = colorTier05
	case "dungeon":
		em.Title = "Quest reward: [" + item + "]"
		em.Description = mdEscape(quest) + " (" + mdEscape(firstNonEmpty(extra, "Dungeon")) + ")"
		em.Color = qcolor(colorDungeon)
	default: // epic, allowlist
		em.Title = "Quest reward: [" + item + "]"
		em.Description = mdEscape(quest)
		em.Color = qcolor(colorNeutral)
	}
	itemURL()
}

// thousands formats 1000 as "1,000".
func thousands(n int) string {
	s := fmt.Sprint(n)
	for i := len(s) - 3; i > 0; i -= 3 {
		s = s[:i] + "," + s[i:]
	}
	return s
}

func firstNonEmpty(a, b string) string {
	if a != "" {
		return a
	}
	return b
}

// auditMark is what the master looter said the item was for.
func auditMark(e *event.Event) string {
	switch e.Get("mark") {
	case "ms":
		return "Main spec"
	case "os":
		return "Off spec"
	case "de":
		return "Disenchant"
	}
	return "Not marked"
}

// auditEmbed: one item handed out by the master looter or traded away.
func auditEmbed(e *event.Event, em *Embed, wowhead string) {
	item := firstNonEmpty(e.Get("item"), "item "+e.Get("itemId"))
	em.Title = "[" + item + "]"
	if c := e.Int("count"); c > 1 {
		em.Title += fmt.Sprintf(" x%d", c)
	}
	em.Title += " → " + firstNonEmpty(e.Get("to"), "unknown player")
	verb := "Master loot"
	if e.Get("sub") == "trade" {
		verb = "Trade"
	}
	em.Description = "**" + auditMark(e) + "** · " + verb
	if e.Get("conf") == "no" {
		em.Description += "\n⚠ The game did not confirm that the item was handed out."
	}
	add := func(name, v string) {
		if v != "" {
			em.Fields = append(em.Fields, EmbedField{Name: name, Value: mdEscape(v), Inline: true})
		}
	}
	add("Where", e.Get("place"))
	add("Last boss", e.Get("boss"))
	if v := e.Int("money"); v > 0 {
		add("Money given", moneyText(v))
	}
	if v := e.Int("gotMoney"); v > 0 {
		add("Money received", moneyText(v))
	}
	if n := e.Int("gotCount"); n > 0 {
		got := e.Get("got") // a long list is shortened to fit the barcode: say how many are missing
		shown := 0
		if got != "" {
			shown = strings.Count(got, "; ") + 1
		}
		if n > shown {
			got = strings.TrimPrefix(fmt.Sprintf("%s; and %d more", got, n-shown), "; ")
		}
		add("Items received", got)
	}
	if c, ok := QualityColors[e.Int("quality")]; ok && e.Get("quality") != "" {
		em.Color = c
	}
	if id := e.Get("itemId"); id != "" && id != "0" && wowhead != "" {
		em.URL = wowhead + "/item=" + id
	}
}

// SearchTag is the searchable word for a post type ("death", "pvp", "need", ...).
func SearchTag(e *event.Event) string {
	switch {
	case e.Type == "test":
		return "test"
	case e.Type == "death" && e.Get("pvp") == "1":
		return "death pvp"
	case e.Type == "loot" && e.Get("roll") == "need":
		return "won roll"
	case e.Type == "loot" && e.Get("roll") == "master":
		return "master loot"
	case e.Type == "equip":
		return "boe equip"
	case e.Type == "dungeon" && e.Get("total") != "":
		return "raid boss"
	case e.Type == "buy":
		return "bought"
	case e.Type == "weekly":
		return "weekly"
	case e.Type == "audit":
		kind := "loot audit "
		if e.Get("sub") == "trade" {
			kind = "trade audit "
		}
		return kind + strings.ToLower(auditMark(e))
	case e.Type == "quest":
		return "quest " + e.Get("sub")
	case e.Type == "pvp":
		return "pvp " + e.Get("sub")
	case e.Type == "unlock":
		switch e.Get("sub") {
		case "dualspec":
			return "dualspec"
		case "epicriding":
			return "riding epic"
		case "profspec":
			return "profession spec"
		case "legacy":
			return "legacy level"
		}
		return "riding"
	}
	return e.Type
}

// Summary is a one-line description (tray "Last post", log).
func Summary(e *event.Event) string {
	m := Build(e, Options{})
	if len(m.Embeds) == 0 {
		return e.Type
	}
	return e.Char + ": " + m.Embeds[0].Title
}

// Build creates the webhook message for an event.
func Build(e *event.Event, o Options) Message {
	em := Embed{Color: colorNeutral}
	wowhead := strings.TrimRight(o.WowheadBase, "/")
	switch e.Type {
	case "loot":
		q := e.Int("quality")
		item := e.Get("item")
		if item == "" {
			item = "item " + e.Get("itemId")
		}
		em.Title = "Looted [" + item + "]"
		if e.Get("roll") == "need" {
			em.Title = "Won [" + item + "]"
			if v := e.Int("rollValue"); v > 0 {
				em.Title += fmt.Sprintf(" (Need %d)", v)
			} else {
				em.Title += " (Need)"
			}
		}
		if e.Get("roll") == "master" {
			em.Title = "Received [" + item + "] (Master Loot)"
		}
		if c := e.Int("count"); c > 1 {
			em.Title += fmt.Sprintf(" x%d", c)
		}
		if id := e.Get("itemId"); id != "" && id != "0" && wowhead != "" {
			em.URL = wowhead + "/item=" + id
		}
		if c, ok := QualityColors[q]; ok {
			em.Color = c
		}
		if n, ok := qualityNames[q]; ok {
			em.Description = n + " " + gearName(e.Get("gear"))
		}
		if st := statsLine(e.Get("stats")); st != "" {
			em.Description += "\n" + st
		}
	case "skill":
		em.Title = fmt.Sprintf("%s skill %d", e.Get("skill"), e.Int("rank"))
		em.Description = fmt.Sprintf("Reached **%d** in %s", e.Int("rank"), mdEscape(e.Get("skill")))
		em.Color = colorSkill
	case "level":
		em.Title = fmt.Sprintf("Reached level %d!", e.Level)
		if z := e.Get("zone"); z != "" {
			em.Description = "in " + mdEscape(z)
		}
		em.Color = classColor(e)
	case "reputation":
		st := e.Int("standing")
		label := Standings[st]
		if label == "" {
			label = fmt.Sprintf("standing %d", st)
		}
		em.Title = fmt.Sprintf("Now %s with %s", label, e.Get("faction"))
		if c, ok := standingColors[st]; ok {
			em.Color = c
		}
	case "death":
		where := e.Get("zone")
		if sz := e.Get("subzone"); sz != "" && sz != where {
			if where != "" {
				where = sz + ", " + where
			} else {
				where = sz
			}
		}
		em.Title = "Died"
		if where != "" {
			em.Title += " in " + where
		}
		if k := e.Get("killer"); k != "" {
			em.Description = "Killed by **" + mdEscape(k) + "**"
		}
		em.Color = classColor(e)
		var milestones []string
		if n := e.Int("deathNo"); n > 0 {
			milestones = append(milestones, fmt.Sprintf("💀 Death #%d!", n))
		}
		if n := e.Int("pvpDeathNo"); n > 0 {
			milestones = append(milestones, fmt.Sprintf("⚔️ Death #%d to another player!", n))
		}
		if e.Get("pvp") == "1" {
			if k := e.Get("killer"); k != "" {
				em.Title += " (PvP)"
				em.Description = pvpKillerLine(k, e.Get("killerClass"), e.Int("killerLevel"))
			} else {
				em.Title += " (PvP)"
			}
			em.Color = colorLoss
		}
		if l := DeathLine(e); l != "" {
			milestones = append(milestones, "*"+mdEscape(l)+"*")
		}
		if len(milestones) > 0 {
			em.Description = strings.TrimSpace(em.Description + "\n" + strings.Join(milestones, "\n"))
		}
	case "buy":
		buyEmbed(e, &em, wowhead)
	case "audit":
		auditEmbed(e, &em, wowhead)
	case "weekly":
		em.Title = "Weekly quest: " + e.Get("item")
		if v := e.Int("value"); v > 0 {
			em.Description = "Vendor value **" + moneyText(v) + "**"
		}
		if c, ok := QualityColors[e.Int("quality")]; ok {
			em.Color = c
		}
		if id := e.Get("itemId"); id != "" && id != "0" && wowhead != "" {
			em.URL = wowhead + "/item=" + id
		}
	case "equip":
		item := e.Get("item")
		em.Title = "Equipped [" + item + "]"
		em.Description = "Bind on Equip"
		if n, ok := qualityNames[e.Int("quality")]; ok {
			em.Description = n + " " + gearName(e.Get("gear")) + " · Bind on Equip"
		}
		if st := statsLine(e.Get("stats")); st != "" {
			em.Description += "\n" + st
		}
		if c, ok := QualityColors[e.Int("quality")]; ok {
			em.Color = c
		}
		if id := e.Get("itemId"); id != "" && id != "0" && wowhead != "" {
			em.URL = wowhead + "/item=" + id
		}
	case "quest":
		questEmbed(e, &em, wowhead)
	case "pvp":
		switch e.Get("sub") {
		case "rank":
			em.Title = e.Char + " reached " + e.Get("extra") + " (Rank " + e.Get("rank") + ")!"
			em.Color = colorTier05
		case "hk":
			em.Title = e.Char + " reached " + thousands(e.Int("count")) + " honorable kills!"
			em.Color = colorLoss
		default: // worldpvp
			who := e.Get("group")
			if who == "" {
				who = e.Char
			}
			em.Title = fmt.Sprintf("%s: %d honorable kills", who, e.Int("count"))
			desc := ""
			if z := e.Get("zone"); z != "" {
				desc = "in " + mdEscape(z)
			}
			if d := e.Int("duration"); d > 0 {
				desc += " (" + fmtDuration(d) + ")"
			}
			if v := e.Get("victims"); v != "" {
				desc += "\n**Killed:** " + mdEscape(v)
			}
			em.Description = strings.TrimSpace(desc)
			em.Color = colorLoss
		}
	case "unlock":
		switch e.Get("sub") {
		case "epicriding":
			em.Title, em.Description, em.Color = "Learned epic riding!", "Epic mount unlocked", colorAttune
		case "dualspec":
			em.Title, em.Description, em.Color = "Unlocked Dual Specialization", "Two talent specs", classColor(e)
		case "profspec":
			em.Title = e.Char + " became " + article(e.Get("skill")) + " " + e.Get("skill") + "!"
			em.Description, em.Color = "Profession specialization", colorAttune
			if p := e.Get("extra"); p != "" {
				em.Description += " (" + mdEscape(p) + ")"
			}
		case "legacy":
			em.Title = fmt.Sprintf("%s reached Legacy level %d!", e.Char, e.Int("rank"))
			em.Description, em.Color = "WoW Forever legacy", colorAttune
			if from := e.Int("from"); from > 0 && e.Int("rank") > from {
				em.Description += fmt.Sprintf(" (+%d)", e.Int("rank")-from)
			}
		default:
			em.Title, em.Description, em.Color = "Learned riding!", "First mount unlocked", colorWin
		}
		if s := e.Get("skill"); s != "" && (e.Get("sub") == "riding" || e.Get("sub") == "epicriding" || e.Get("sub") == "") {
			em.Description += " (" + mdEscape(s) + ")"
		}
	case "recipe":
		em.Title = "Learned [" + e.Get("item") + "]"
		if l := e.Get("learned"); l != "" {
			em.Description = "Can now make **" + mdEscape(l) + "**"
		}
		if c, ok := QualityColors[e.Int("quality")]; ok {
			em.Color = c
		}
		if id := e.Get("itemId"); id != "" && id != "0" && wowhead != "" {
			em.URL = wowhead + "/item=" + id
		}
	case "dungeon":
		boss, inst := e.Get("encounter"), e.Get("instance")
		n := e.Int("bosses")
		if total := e.Int("total"); total > 0 { // current-tier raid: one post per boss with the progress
			if n >= total {
				em.Title = fmt.Sprintf("%s cleared! (%d/%d)", inst, n, total)
				em.Description = "Last boss: **" + mdEscape(boss) + "**"
			} else {
				em.Title = "Defeated " + boss
				em.Description = fmt.Sprintf("**%d/%d** bosses in %s", n, total, mdEscape(inst))
			}
			em.Color = colorDungeon
			break
		}
		// summary when leaving an instance without a known final boss (no encounterId); a boss post
		// with shotSeq only points to its kill screenshot (taken while the group was deciding)
		if e.Get("shotSeq") != "" && e.Get("encounterId") == "" {
			em.Title = fmt.Sprintf("%d boss", n)
			if n != 1 {
				em.Title += "es"
			}
			em.Title += " defeated"
			if inst != "" {
				em.Title = inst + ": " + em.Title
			}
			if boss != "" {
				em.Description = "Last: " + mdEscape(boss)
			}
		} else {
			em.Title = "Defeated " + boss
			if inst != "" {
				em.Title += " - " + inst
			}
			em.Description = "Cleared!"
		}
		if d := e.Int("duration"); d > 0 {
			em.Fields = append(em.Fields, EmbedField{Name: "Time", Value: fmtDuration(d), Inline: true})
		}
		if n > 0 {
			em.Fields = append(em.Fields, EmbedField{Name: "Bosses", Value: fmt.Sprint(n), Inline: true})
		}
		em.Color = colorDungeon
	case "bg":
		bg := e.Get("bg")
		switch e.Get("result") {
		case "win":
			em.Title, em.Color = "Victory in "+bg, colorWin
		case "loss":
			em.Title, em.Color = "Defeat in "+bg, colorLoss
		default:
			em.Title = "Draw in " + bg
		}
		add := func(name, key string) {
			if v := e.Get(key); v != "" {
				em.Fields = append(em.Fields, EmbedField{Name: name, Value: mdEscape(v), Inline: true})
			}
		}
		add("Killing blows", "kb")
		add("Honorable kills", "hk")
		add("Deaths", "deaths")
		if e.Get("hk") != "" && e.Get("deaths") != "" { // K/D = honorable kills per death
			kills, d := float64(e.Int("hk")), float64(e.Int("deaths"))
			if d < 1 {
				d = 1
			}
			em.Fields = append(em.Fields, EmbedField{Name: "K/D", Value: fmt.Sprintf("%.2f", kills/d), Inline: true})
		}
		add("Honor", "honor")
		if r := bgRep(e.Get("rep")); r != "" {
			em.Fields = append(em.Fields, EmbedField{Name: "Reputation", Value: r, Inline: true})
		}
		if d := e.Int("duration"); d > 0 {
			em.Fields = append(em.Fields, EmbedField{Name: "Duration", Value: fmtDuration(d), Inline: true})
		}
	case "legacy":
		em.Title = "Legacy challenge: " + e.Get("text")
		var lines []string
		if lv := e.Int("llvl"); lv > 0 {
			l := fmt.Sprintf("**Legacy level %d**", lv)
			if up := e.Int("lup"); up > 0 {
				l += fmt.Sprintf(" (+%d)", up)
			}
			lines = append(lines, l)
		}
		if g := e.Get("group"); g != "" {
			lines = append(lines, mdEscape(g))
		}
		em.Description = strings.Join(lines, "\n")
		if id := e.Get("achievementId"); id != "" && id != "0" && wowhead != "" {
			em.URL = wowhead + "/achievement=" + id
		}
		em.Color = colorLegacy
	case "rare":
		npc := e.Get("npc")
		em.Title = "Killed " + npc
		kind := "Rare"
		switch e.Get("classification") {
		case "rareelite":
			kind = "Rare Elite"
			em.Color = colorRareElite
		case "worldboss":
			kind = "World Boss"
			em.Color = colorDungeon
		default:
			em.Color = colorRare
		}
		if lvl := e.Int("mobLevel"); lvl > 0 {
			kind += fmt.Sprintf(", level %d", lvl)
		}
		where := e.Get("subzone")
		if z := e.Get("zone"); z != "" && z != where {
			if where != "" {
				where += ", " + z
			} else {
				where = z
			}
		}
		em.Description = kind
		if where != "" {
			em.Description += " - " + mdEscape(where)
		}
		if id := e.Get("npcId"); id != "" && id != "0" && wowhead != "" {
			em.URL = wowhead + "/npc=" + id
		}
	case "test":
		em.Title = "NAVTOK is connected"
		em.Description = "If you can read this, milestones from WoW Forever will show up here."
		em.Color = colorWin
	default:
		em.Title = titleCase(e.Type)
	}
	// events merged into this post (addon Merge.lua): one line each
	if more := e.Get("more"); more != "" {
		var b strings.Builder
		for _, l := range strings.Split(more, "; ") {
			if l = strings.TrimSpace(l); l != "" {
				b.WriteString("\n• " + mdEscape(l))
			}
		}
		em.Description = strings.TrimPrefix(em.Description+b.String(), "\n")
	}
	// A group post is made by ONE member (the alphabetically first), but it is everyone's: the
	// header and the search line name the whole group instead of only the poster.
	members := ""
	if g := oneLine(e.Get("group")); strings.Contains(g, ",") && (e.Type == "dungeon" || e.Type == "rare" || e.Type == "bg") {
		members = g
	} else if g != "" && (e.Type == "dungeon" || e.Type == "rare" || e.Type == "bg") {
		em.Fields = append(em.Fields, EmbedField{Name: "Group", Value: mdEscape(g)})
	}
	// titles are built from game text (item, zone, quest, character names): escape markdown
	em.Title = mdEscape(oneLine(em.Title))
	if e.Test && e.Type != "test" {
		em.Title = "[TEST] " + em.Title
	}
	if e.Late {
		em.Title += " (late)"
	}
	author := oneLine(e.Char)
	if e.Realm != "" {
		author += " - " + e.Realm
	}
	if e.Level > 0 && e.Type != "level" {
		author += fmt.Sprintf(" (%d)", e.Level)
	}
	if members != "" {
		author = members
	}
	em.Author = &EmbedAuthor{Name: author}
	em.Timestamp = time.Unix(e.TS, 0).UTC().Format(time.RFC3339)
	em.Footer = &EmbedFooter{Text: "NAVTOK DISCORD"}
	// A small grey line of plain text: Discord search reliably indexes message text (not embeds),
	// so "Kjell death" or "Kjell need" finds the posts.
	who := oneLine(e.Char)
	if members != "" {
		who = members // "Kjell dungeon" finds the post whoever of the group posted it
	}
	msg := Sanitize(Message{Content: "-# " + mdEscape(who) + " · " + SearchTag(e), Embeds: []Embed{em}})
	if o.HasImage {
		msg.Embeds[0].Image = &EmbedImage{URL: "attachment://" + ImageName}
		msg.Attachments = []Attachment{{ID: 0, Filename: ImageName}}
	}
	return msg
}
