//go:build windows

package api

import (
	"golang.org/x/sys/windows"
)

func diskFreeBytes(path string) (int64, error) {
	ptr, err := windows.UTF16PtrFromString(path)
	if err != nil {
		return 0, err
	}
	var freeAvailable, totalBytes, totalFree uint64
	if err := windows.GetDiskFreeSpaceEx(ptr, &freeAvailable, &totalBytes, &totalFree); err != nil {
		return 0, err
	}
	return int64(freeAvailable), nil
}
