#ifndef RUNNER_WINDOW_LAYOUT_H_
#define RUNNER_WINDOW_LAYOUT_H_

#include <windows.h>

// Geometry is private to this user and machine. Never persist a minimized
// or hidden state. Remember the normal rectangle independently of maximization.
namespace window_layout {
bool Restore(HWND hwnd, bool* maximized);
bool Reset(HWND hwnd);
void EnsureVisible(HWND hwnd);
void Save(HWND hwnd, bool maximized);
void Clear();
}  // namespace window_layout

#endif  // RUNNER_WINDOW_LAYOUT_H_
