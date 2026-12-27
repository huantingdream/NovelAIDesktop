#ifndef RUNNER_IMAGE_CLIPBOARD_H_
#define RUNNER_IMAGE_CLIPBOARD_H_

#include <windows.h>

#include <cstdint>
#include <vector>

bool CopyPngToClipboard(HWND owner, const std::vector<uint8_t>& png);
std::vector<std::vector<uint8_t>> ReadImagesFromClipboard(HWND owner);

#endif  // RUNNER_IMAGE_CLIPBOARD_H_
