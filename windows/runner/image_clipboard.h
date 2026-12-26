#ifndef RUNNER_IMAGE_CLIPBOARD_H_
#define RUNNER_IMAGE_CLIPBOARD_H_

#include <windows.h>

#include <cstdint>
#include <vector>

bool CopyPngToClipboard(HWND owner, const std::vector<uint8_t>& png);

#endif  // RUNNER_IMAGE_CLIPBOARD_H_
