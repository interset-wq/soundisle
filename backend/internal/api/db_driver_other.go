//go:build !android

package api

import _ "modernc.org/sqlite"

// Desktop platforms keep the pure-Go driver so builds stay cgo-free.
const sqliteDriverName = "sqlite"
