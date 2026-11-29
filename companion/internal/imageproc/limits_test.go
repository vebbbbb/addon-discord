package imageproc

import (
	"bytes"
	"encoding/binary"
	"hash/crc32"
	"image"
	"image/png"
	"os"
	"path/filepath"
	"testing"
)

// A tiny file whose header claims a gigantic picture must be refused before decoding.
func TestDecompressionBombRefused(t *testing.T) {
	var buf bytes.Buffer
	png.Encode(&buf, image.NewGray(image.Rect(0, 0, 4, 4)))
	b := buf.Bytes()
	// IHDR data starts at 16: width, height (big endian); fix the chunk CRC after patching
	binary.BigEndian.PutUint32(b[16:], 100000)
	binary.BigEndian.PutUint32(b[20:], 100000)
	binary.BigEndian.PutUint32(b[29:], crc32.ChecksumIEEE(b[12:29]))
	p := filepath.Join(t.TempDir(), "WoWScrnShot_010126_000000.png")
	os.WriteFile(p, b, 0o644)
	if _, err := Load(p); err == nil {
		t.Fatal("100000x100000 picture accepted")
	}
	if CheckSize(3840, 2160) != nil || CheckSize(7680, 4320) != nil {
		t.Fatal("4K/8K screenshots must be accepted")
	}
}
