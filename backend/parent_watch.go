package main

import (
	"os"
	"time"
)

// watchParent polls parentPid and asks the core to shut down once the desktop
// app that started it is gone. The app normally stops the process itself, but
// Windows exits without running Dart cleanup, which used to leave a stale core
// holding the port and discovery file.
func watchParent(parentPid int, stop chan<- os.Signal) {
	ticker := time.NewTicker(2 * time.Second)
	defer ticker.Stop()
	for range ticker.C {
		if processAlive(parentPid) {
			continue
		}
		select {
		case stop <- os.Interrupt:
		default:
		}
		return
	}
}
