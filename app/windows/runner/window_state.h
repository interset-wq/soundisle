#ifndef RUNNER_WINDOW_STATE_H_
#define RUNNER_WINDOW_STATE_H_

#include <windows.h>

// Remembers the window size, position and maximized state across launches so
// the desktop app opens where the user left it.
struct WindowState {
  // Restored (non-maximized) bounds in physical pixels, screen coordinates.
  RECT bounds{};
  bool maximized = false;
};

// Reads the persisted state from HKCU. Returns false when nothing was stored or
// the stored rectangle no longer fits a monitor, for example after a display
// layout change.
bool LoadWindowState(WindowState* state);

// Persists the current window placement.
void SaveWindowState(HWND window);

#endif  // RUNNER_WINDOW_STATE_H_
