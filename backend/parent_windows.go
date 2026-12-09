//go:build windows

package main

import "syscall"

const (
	synchronize = 0x00100000
	waitTimeout = 0x00000102
)

// processAlive reports whether pid still exists. Opening a terminated process
// fails; a live one stays non-signaled when polled with a zero timeout.
func processAlive(pid int) bool {
	handle, err := syscall.OpenProcess(synchronize, false, uint32(pid))
	if err != nil {
		return false
	}
	defer syscall.CloseHandle(handle)
	state, err := syscall.WaitForSingleObject(handle, 0)
	if err != nil {
		return true
	}
	return state == waitTimeout
}
