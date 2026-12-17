//go:build android

package api

import _ "github.com/mattn/go-sqlite3"

// Android uses the cgo driver: modernc.org/sqlite's transpiled musl libc takes
// legacy stat/lstat syscalls on x86_64, and Android's seccomp policy kills the
// process with SIGSYS. The gomobile build already runs cgo via the NDK.
const sqliteDriverName = "sqlite3"
