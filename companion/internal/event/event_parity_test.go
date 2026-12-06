package event

import (
	"os"
	"regexp"
	"strings"
	"testing"
)

// The payload layout lives in three places: Barcode.lua (encoder), this package (decoder) and
// docs/barcode.md. These tests fail as soon as one of them drifts.

func readRepo(t *testing.T, rel string) string {
	t.Helper()
	b, err := os.ReadFile("../../../" + rel)
	if err != nil {
		t.Fatal(err)
	}
	return string(b)
}

// luaBlock returns the body of `B.<name> = { ... }` (no nested braces at the top level needed).
func luaBlock(t *testing.T, src, name string) string {
	t.Helper()
	i := strings.Index(src, "B."+name+" = {")
	if i < 0 {
		t.Fatalf("B.%s not found in Barcode.lua", name)
	}
	depth, start := 0, i+len("B."+name+" = ")
	for j := start; j < len(src); j++ {
		switch src[j] {
		case '{':
			depth++
		case '}':
			depth--
			if depth == 0 {
				return src[start+1 : j]
			}
		}
	}
	t.Fatalf("B.%s not closed", name)
	return ""
}

var (
	luaListRe = regexp.MustCompile(`(\w+)\s*=\s*\{([^}]*)\}`)
	luaStrRe  = regexp.MustCompile(`"(\w+)"`)
	luaCodeRe = regexp.MustCompile(`(\w+)\s*=\s*"(\w)"`)
)

func luaLists(t *testing.T, name string) map[string][]string {
	src := readRepo(t, "addon/NavtokDiscord/Barcode.lua")
	out := map[string][]string{}
	for _, m := range luaListRe.FindAllStringSubmatch(luaBlock(t, src, name), -1) {
		var names []string
		for _, s := range luaStrRe.FindAllStringSubmatch(m[2], -1) {
			names = append(names, s[1])
		}
		out[m[1]] = names
	}
	return out
}

func TestFieldsMatchLuaEncoder(t *testing.T) {
	lua := luaLists(t, "FIELDS")
	if len(lua) != len(fields) {
		t.Errorf("Lua has %d types, Go %d", len(lua), len(fields))
	}
	for typ, want := range lua {
		if got := strings.Join(fields[typ], ","); got != strings.Join(want, ",") {
			t.Errorf("%s: Go fields %s, Lua %s", typ, got, strings.Join(want, ","))
		}
	}
}

func TestTypeCodesMatchLuaEncoder(t *testing.T) {
	src := readRepo(t, "addon/NavtokDiscord/Barcode.lua")
	n := 0
	for _, m := range luaCodeRe.FindAllStringSubmatch(luaBlock(t, src, "TYPE_CODES"), -1) {
		n++
		if typeCodes[m[2]] != m[1] {
			t.Errorf("code %s: Lua %s, Go %q", m[2], m[1], typeCodes[m[2]])
		}
	}
	if n != len(typeCodes) {
		t.Errorf("Lua has %d codes, Go %d", n, len(typeCodes))
	}
}

// Every type has a docs row listing its fields in order and its shortening order.
func TestDocsTableMatchesEncoder(t *testing.T) {
	doc := readRepo(t, "docs/barcode.md")
	trim := luaLists(t, "TRIM_ORDER")
	rows := map[string][]string{}
	for _, line := range strings.Split(doc, "\n") {
		cols := strings.Split(line, "|")
		if len(cols) == 6 && strings.HasPrefix(strings.TrimSpace(cols[1]), "`") {
			rows[strings.TrimSpace(cols[2])] = cols
		}
	}
	for code, typ := range typeCodes {
		cols, ok := rows[typ]
		if !ok {
			t.Errorf("docs/barcode.md has no row for %s", typ)
			continue
		}
		if strings.Trim(strings.TrimSpace(cols[1]), "`") != code {
			t.Errorf("%s: docs code %s, want %s", typ, cols[1], code)
		}
		// fields in order (annotations in parentheses are skipped)
		text := regexp.MustCompile(`\([^()]*(\([^()]*\)[^()]*)*\)`).ReplaceAllString(cols[3], "")
		pos := 0
		for _, f := range fields[typ] {
			if f == "more" && !strings.Contains(text[pos:], "more") {
				continue // documented once for every type below the table
			}
			re := regexp.MustCompile(`\b` + f + `\b`)
			loc := re.FindStringIndex(text[pos:])
			if loc == nil {
				t.Errorf("%s: field %s missing or out of order in docs", typ, f)
				continue
			}
			pos += loc[1]
		}
		var want []string
		for _, f := range trim[typ] {
			if f != "more" {
				want = append(want, f)
			}
		}
		if got := strings.TrimSpace(cols[4]); got != strings.Join(want, ", ") {
			t.Errorf("%s: docs shortening order %q, Barcode.lua %q", typ, got, strings.Join(want, ", "))
		}
	}
}
