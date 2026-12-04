// fakeshot writes a fake WoW screenshot carrying a NAVTOK barcode - a developer tool to test the
// companion without the game:
//
//	go run ./companion/cmd/fakeshot -dir "<client>/Screenshots" -type level -level 42
package main

import (
	"bytes"
	"flag"
	"fmt"
	"image"
	"image/color"
	"image/draw"
	"image/jpeg"
	_ "image/png"
	"os"
	"path/filepath"
	"time"

	xdraw "golang.org/x/image/draw"
	_ "golang.org/x/image/webp"

	"github.com/vebbbbb/addon-discord/companion/internal/barcode"
	"github.com/vebbbbb/addon-discord/companion/internal/event"
)

func main() {
	dir := flag.String("dir", ".", "Screenshots folder")
	typ := flag.String("type", "level", "event type: "+fmt.Sprint(event.Types))
	char := flag.String("char", "Navtok", "character name")
	level := flag.Int("level", 60, "character level")
	w := flag.Int("w", 1920, "width")
	h := flag.Int("h", 1080, "height")
	q := flag.Int("q", 75, "JPEG quality")
	test := flag.Bool("test", true, "mark as test event")
	base := flag.String("image", "", "use this picture (jpg, png or webp) as the screenshot instead of the plain gradient")
	zone := flag.String("zone", "", "zone text of a level event (default Elwynn Forest)")
	classID := flag.Int("class", 8, "class id (1 warrior, 2 paladin, 3 hunter, 4 rogue, 5 priest, 7 shaman, 8 mage, 9 warlock, 11 druid)")
	flag.Parse()
	samples := map[string]map[string]string{
		"loot":       {"itemId": "19019", "quality": "5", "count": "1", "item": "Thunderfury, Blessed Blade of the Windseeker"},
		"skill":      {"skill": "Mining", "rank": "300"},
		"level":      {"zone": "Elwynn Forest"},
		"reputation": {"faction": "Stormwind", "standing": "8"},
		"death":      {"zone": "Stranglethorn Vale", "subzone": "Booty Bay", "killer": "Bloodsail Swashbuckler"},
		"dungeon":    {"encounterId": "0", "encounter": "Edwin VanCleef", "instance": "The Deadmines"},
		"bg":         {"bg": "Warsong Gulch", "result": "win", "duration": "1234", "kb": "7", "hk": "31", "deaths": "2", "honor": "412"},
		"legacy":     {"achievementId": "62382", "text": "Explorer", "group": "Adventure"},
		"equip":      {"itemId": "12640", "quality": "4", "slot": "1", "item": "Lionheart Helm"},
		"buy":        {"itemId": "228294", "quality": "4", "item": "Magician's Cord", "cost": "100", "currencyId": "3469", "gear": "4.1.WAIST"},
		"recipe":     {"itemId": "13518", "quality": "2", "item": "Recipe: Flask of Petrification", "learned": "Flask of Petrification"},
		"quest":      {"sub": "attunement", "questId": "6502", "itemId": "16309", "quality": "4", "item": "Drakefire Amulet", "extra": "Onyxia's Lair", "quest": "Drakefire Amulet"},
		"unlock":     {"sub": "epicriding", "skill": "Horse Riding", "rank": "150"},
		"pvp":        {"sub": "worldpvp", "count": "9", "zone": "Hillsbrad Foothills", "duration": "720", "group": "Kjell, Rune, Veb", "victims": "Ganker, Shadowpriest"},
		"rare":       {"npcId": "522", "classification": "rareelite", "mobLevel": "35", "npc": "Mor'Ladim", "zone": "Duskwood", "subzone": "Tranquil Gardens Cemetery"},
	}
	data, ok := samples[*typ]
	if !ok {
		fmt.Fprintln(os.Stderr, "unknown type", *typ)
		os.Exit(2)
	}
	if *zone != "" && *typ == "level" {
		data = map[string]string{"zone": *zone}
	}
	now := time.Now()
	e := &event.Event{Type: *typ, Test: *test, TS: now.Unix(), Seq: int64(now.Nanosecond() % 100000), Char: *char, ClassID: *classID, Level: *level, Data: data}
	g, err := barcode.Encode(event.EncodePayload(e))
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
	code := barcode.Render(g, barcode.ModulePx, barcode.Quiet)
	img := image.NewRGBA(image.Rect(0, 0, *w, *h))
	for y := 0; y < *h; y++ {
		for x := 0; x < *w; x++ {
			img.Set(x, y, color.RGBA{uint8(40 + x*80 / *w), uint8(60 + y*100 / *h), 90, 255})
		}
	}
	if *base != "" {
		f, err := os.Open(*base)
		if err != nil {
			fmt.Fprintln(os.Stderr, err)
			os.Exit(1)
		}
		pic, _, err := image.Decode(f)
		f.Close()
		if err != nil {
			fmt.Fprintln(os.Stderr, "cannot read the picture:", err)
			os.Exit(1)
		}
		xdraw.CatmullRom.Scale(img, img.Bounds(), pic, pic.Bounds(), xdraw.Src, nil)
	}
	draw.Draw(img, code.Bounds().Add(image.Pt(*w-code.Bounds().Dx(), 0)), code, image.Point{}, draw.Src)
	var buf bytes.Buffer
	jpeg.Encode(&buf, img, &jpeg.Options{Quality: *q})
	os.MkdirAll(*dir, 0o755)
	p := filepath.Join(*dir, "WoWScrnShot_"+now.Format("010206_150405")+".jpg")
	if err := os.WriteFile(p, buf.Bytes(), 0o644); err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
	fmt.Println(p)
}
