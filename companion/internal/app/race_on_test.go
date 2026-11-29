//go:build race

package app

// raceEnabled: the race detector makes image work ~10x slower, so latency targets do not apply.
const raceEnabled = true
