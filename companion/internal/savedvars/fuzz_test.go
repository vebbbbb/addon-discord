package savedvars

import (
	"strings"
	"testing"
)

// FuzzParse: SavedVariables are parsed, never executed; any file content must be handled
// without panics or runaway memory.
func FuzzParse(f *testing.F) {
	f.Add("NavtokDiscordDB = {\n[\"chars\"] = {\n[\"A-B\"] = {\n[\"events\"] = {\n\"{\\\"id\\\":\\\"1.1\\\"}\", -- [1]\n},\n},\n},\n}\n")
	f.Add("X = {{{{{{{{{{")
	f.Add("X = \"\\9999\" Y = -0x1p4 Z = [[long]]")
	f.Add("X = " + strings.Repeat("{", 100))
	f.Fuzz(func(t *testing.T, src string) {
		g, err := Parse(src)
		if err != nil {
			return
		}
		Events(g)
		Settings(g)
	})
}
