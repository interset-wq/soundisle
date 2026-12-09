package main

import (
	"os"
	"os/exec"
	"runtime"
	"testing"
)

func TestProcessAlive(t *testing.T) {
	if !processAlive(os.Getpid()) {
		t.Fatal("current process must be reported alive")
	}

	var cmd *exec.Cmd
	if runtime.GOOS == "windows" {
		cmd = exec.Command("cmd", "/c", "exit", "0")
	} else {
		cmd = exec.Command("true")
	}
	if err := cmd.Run(); err != nil {
		t.Fatalf("run helper: %v", err)
	}
	if cmd.Process == nil {
		t.Fatal("helper process was not started")
	}
	if processAlive(cmd.Process.Pid) {
		t.Fatalf("finished process %d still reported alive", cmd.Process.Pid)
	}
}
