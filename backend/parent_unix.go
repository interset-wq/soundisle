//go:build !windows

package main

import (
	"errors"
	"syscall"
)

// processAlive reports whether pid still exists. Signal 0 only checks
// liveness; EPERM means the process exists but belongs to another user.
func processAlive(pid int) bool {
	err := syscall.Kill(pid, 0)
	return err == nil || errors.Is(err, syscall.EPERM)
}
