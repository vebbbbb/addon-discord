package event

import "testing"

// FuzzParsePayload: barcode payloads are untrusted; parsing must never panic, and whatever it
// accepts must re-encode to something it accepts again.
func FuzzParsePayload(f *testing.F) {
	f.Add([]byte("L\x1f\x1f1764160000\x1f42\x1fNavtok\x1f8\x1f60\x1f19019\x1f5\x1f1\x1fThunderfury"))
	f.Add([]byte("G\x1fT\x1f1\x1f1\x1fA\x1f1\x1f1\x1f62019\x1fExpert\x1fTradeskills\x1f7\x1f1\x1fa; b"))
	f.Add([]byte("\x1f\x1f\x1f\x1f\x1f\x1f\x1f"))
	f.Fuzz(func(t *testing.T, p []byte) {
		e, err := ParsePayload(p)
		if err != nil {
			return
		}
		if _, err := ParsePayload(EncodePayload(e)); err != nil {
			t.Fatalf("re-encode of %q: %v", p, err)
		}
	})
}
