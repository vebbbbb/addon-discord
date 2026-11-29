package barcode

import (
	"image"
	"testing"
)

// FuzzParseFrame: any byte sequence read from the grid must be rejected or parsed without panics.
func FuzzParseFrame(f *testing.F) {
	frame, _ := BuildFrame([]byte("L\x1f\x1f1764160000\x1f1\x1fA\x1f1\x1f60\x1f19019"))
	f.Add(frame)
	f.Add([]byte("NV\x01\xff"))
	f.Add([]byte{})
	f.Fuzz(func(t *testing.T, data []byte) {
		p, _, ok := parseFrame(data)
		if ok && len(p) > MaxPayload {
			t.Fatalf("payload of %d bytes accepted", len(p))
		}
	})
}

// FuzzDecode: random pictures (and real barcodes with flipped bytes) never crash the decoder.
func FuzzDecode(f *testing.F) {
	g, _ := Encode([]byte("V\x1f\x1f1764160000\x1f3\x1fNavtok\x1f8\x1f42\x1fElwynn"))
	code := Render(g, 2, Quiet)
	f.Add(uint8(code.Bounds().Dx()), code.Pix[:min(len(code.Pix), 4096)], uint16(0))
	f.Add(uint8(10), []byte{0, 255, 0, 255}, uint16(7))
	f.Fuzz(func(t *testing.T, w uint8, pix []byte, flip uint16) {
		width := int(w)%200 + 1
		if len(pix) == 0 {
			return
		}
		height := min(len(pix)/width+1, 200)
		img := image.NewGray(image.Rect(0, 0, width, height))
		for i := range img.Pix {
			img.Pix[i] = pix[i%len(pix)]
		}
		if n := len(img.Pix); n > 0 {
			img.Pix[int(flip)%n] ^= 0xff
		}
		res, err := Decode(img)
		if err == nil && (res == nil || len(res.Payload) > MaxPayload) {
			t.Fatal("bad result")
		}
	})
}
