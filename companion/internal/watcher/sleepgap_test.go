package watcher

import (
	"testing"
	"time"
)

func TestSleepGap(t *testing.T) {
	t0 := time.Date(2026, 12, 1, 10, 0, 0, 0, time.UTC)
	if g := SleepGap(t0, t0.Add(30*time.Minute), AliveEvery); g != 0 {
		t.Fatalf("normal tick reported a gap: %v", g)
	}
	if g := SleepGap(t0, t0.Add(44*time.Minute), AliveEvery); g != 0 {
		t.Fatalf("slightly late tick reported a gap: %v", g)
	}
	if g := SleepGap(t0, t0.Add(5*time.Hour+31*time.Minute), AliveEvery); g != 5*time.Hour+31*time.Minute {
		t.Fatalf("sleep not reported: %v", g)
	}
}

func TestMaxConcurrentScreenshotsIsSmall(t *testing.T) {
	if MaxConcurrent < 1 || MaxConcurrent > 4 {
		t.Fatalf("MaxConcurrent %d: a decoded 4K image is ~20 MB", MaxConcurrent)
	}
}
