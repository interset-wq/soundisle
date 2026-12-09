#include "window_state.h"

#include <algorithm>

namespace {

constexpr wchar_t kRegistryKey[] = L"Software\\Soundisle\\Window";
constexpr wchar_t kBoundsValue[] = L"Bounds";
constexpr wchar_t kMaximizedValue[] = L"Maximized";

// Keep a restored window usable: below this it is easier to reset to the
// default size than to fight a sliver of a window.
constexpr LONG kMinWidth = 800;
constexpr LONG kMinHeight = 520;

// A window must keep at least this much of its title bar on screen.
constexpr LONG kMinVisibleWidth = 160;
constexpr LONG kMinVisibleHeight = 80;

struct StoredBounds {
  LONG left;
  LONG top;
  LONG width;
  LONG height;
};

// Reads a REG_BINARY value into |buffer|. Returns the number of bytes read.
DWORD ReadBinary(const wchar_t* name, void* buffer, DWORD size) {
  DWORD type = 0;
  DWORD bytes = size;
  const LSTATUS status =
      RegGetValueW(HKEY_CURRENT_USER, kRegistryKey, name, RRF_RT_REG_BINARY,
                   &type, buffer, &bytes);
  if (status != ERROR_SUCCESS || type != REG_BINARY) return 0;
  return bytes;
}

DWORD ReadDword(const wchar_t* name, DWORD fallback) {
  DWORD type = 0;
  DWORD value = fallback;
  DWORD bytes = sizeof(value);
  const LSTATUS status =
      RegGetValueW(HKEY_CURRENT_USER, kRegistryKey, name,
                   RRF_RT_REG_DWORD, &type, &value, &bytes);
  if (status != ERROR_SUCCESS || type != REG_DWORD) return fallback;
  return value;
}

// Fits |bounds| into a monitor's work area. Returns false when no monitor
// still shows enough of the window to be draggable.
bool FitToWorkArea(RECT* bounds) {
  HMONITOR monitor = MonitorFromRect(bounds, MONITOR_DEFAULTTONULL);
  if (monitor == nullptr) return false;

  MONITORINFO info{};
  info.cbSize = sizeof(MONITORINFO);
  if (!GetMonitorInfoW(monitor, &info)) return false;
  const RECT work = info.rcWork;

  const bool reachable =
      bounds->right > work.left + kMinVisibleWidth &&
      bounds->left < work.right - kMinVisibleWidth &&
      bounds->bottom > work.top + kMinVisibleHeight &&
      bounds->top < work.bottom - kMinVisibleHeight;
  if (!reachable) return false;

  const LONG work_width = work.right - work.left;
  const LONG work_height = work.bottom - work.top;
  const LONG width =
      std::clamp<LONG>(bounds->right - bounds->left, kMinWidth, work_width);
  const LONG height =
      std::clamp<LONG>(bounds->bottom - bounds->top, kMinHeight, work_height);
  const LONG left = std::clamp(bounds->left, work.left, work.right - width);
  const LONG top = std::clamp(bounds->top, work.top, work.bottom - height);

  *bounds = RECT{left, top, left + width, top + height};
  return true;
}

}  // namespace

bool LoadWindowState(WindowState* state) {
  if (state == nullptr) return false;

  StoredBounds stored{};
  const DWORD bytes = ReadBinary(kBoundsValue, &stored, sizeof(stored));
  if (bytes != sizeof(stored)) return false;
  if (stored.width <= 0 || stored.height <= 0) return false;

  RECT bounds{stored.left, stored.top, stored.left + stored.width,
              stored.top + stored.height};
  if (!FitToWorkArea(&bounds)) return false;

  state->bounds = bounds;
  state->maximized = ReadDword(kMaximizedValue, 0) != 0;
  return true;
}

void SaveWindowState(HWND window) {
  if (window == nullptr) return;

  WINDOWPLACEMENT placement{};
  placement.length = sizeof(WINDOWPLACEMENT);
  if (!GetWindowPlacement(window, &placement)) return;

  // rcNormalPosition is the right rectangle when maximized or minimized;
  // otherwise the live window rectangle is the exact current placement.
  RECT bounds = placement.rcNormalPosition;
  if (placement.showCmd == SW_SHOWNORMAL &&
      !GetWindowRect(window, &bounds)) {
    return;
  }
  if (bounds.right <= bounds.left || bounds.bottom <= bounds.top) return;

  const StoredBounds stored{bounds.left, bounds.top, bounds.right - bounds.left,
                            bounds.bottom - bounds.top};

  HKEY key = nullptr;
  const LSTATUS opened = RegCreateKeyExW(
      HKEY_CURRENT_USER, kRegistryKey, 0, nullptr, 0, KEY_SET_VALUE, nullptr,
      &key, nullptr);
  if (opened != ERROR_SUCCESS || key == nullptr) return;

  RegSetValueExW(key, kBoundsValue, 0, REG_BINARY,
                 reinterpret_cast<const BYTE*>(&stored), sizeof(stored));
  const DWORD maximized =
      placement.showCmd == SW_SHOWMAXIMIZED ? 1 : 0;
  RegSetValueExW(key, kMaximizedValue, 0, REG_DWORD,
                 reinterpret_cast<const BYTE*>(&maximized), sizeof(maximized));
  RegCloseKey(key);
}
