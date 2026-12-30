#include "image_clipboard.h"

#include <shellapi.h>
#include <wincodec.h>
#include <wrl/client.h>

#include <algorithm>
#include <cstring>
#include <cwchar>
#include <limits>
#include <memory>
#include <string>
#include <type_traits>
#include <utility>

namespace {

using Microsoft::WRL::ComPtr;
using ClipboardMemory =
    std::unique_ptr<std::remove_pointer_t<HGLOBAL>, decltype(&::GlobalFree)>;

// Windows takes ownership of a movable block only if SetClipboardData succeeds.
ClipboardMemory Allocate(SIZE_T size) {
  return ClipboardMemory(::GlobalAlloc(GMEM_MOVEABLE, size), &::GlobalFree);
}

bool Publish(UINT format, ClipboardMemory& memory) {
  if (!::SetClipboardData(format, memory.get())) return false;
  memory.release();
  return true;
}

constexpr size_t kMaxImages = 16;
constexpr size_t kMaxBytes = 32u * 1024u * 1024u;
constexpr size_t kTotalBytes = 96u * 1024u * 1024u;
using Bytes = std::vector<uint8_t>;

bool HasImageHeader(const BYTE* data, size_t size) {
  return size >= 12 &&
         (std::memcmp(data, "\x89PNG\r\n\x1a\n", 8) == 0 ||
          std::memcmp(data, "\xff\xd8\xff", 3) == 0 ||
          std::memcmp(data, "GIF87a", 6) == 0 ||
          std::memcmp(data, "GIF89a", 6) == 0 ||
          (std::memcmp(data, "RIFF", 4) == 0 &&
           std::memcmp(data + 8, "WEBP", 4) == 0));
}

// Explorer supplies a typed CF_HDROP list. Never open CF_TEXT, URLs, shell
// shortcuts or network shares, even when their names end in an image suffix.
bool IsLocalImage(const std::wstring& path) {
  if (path.size() < 7 || path[1] != L':' || path[2] != L'\\' ||
      path.find(L':', 2) != std::wstring::npos) {
    return false;
  }
  const auto dot = path.find_last_of(L'.');
  if (dot == std::wstring::npos) return false;
  const wchar_t* ext = path.c_str() + dot;
  if (_wcsicmp(ext, L".png") && _wcsicmp(ext, L".jpg") &&
      _wcsicmp(ext, L".jpeg") && _wcsicmp(ext, L".gif") &&
      _wcsicmp(ext, L".webp")) {
    return false;
  }
  const UINT drive = ::GetDriveTypeW(path.substr(0, 3).c_str());
  return drive == DRIVE_FIXED || drive == DRIVE_REMOVABLE ||
         drive == DRIVE_RAMDISK || drive == DRIVE_CDROM;
}

Bytes ReadImageFile(const std::wstring& path, size_t budget) {
  if (!IsLocalImage(path)) return {};
  const DWORD attrs = ::GetFileAttributesW(path.c_str());
  if (attrs == INVALID_FILE_ATTRIBUTES ||
      (attrs & (FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT |
                FILE_ATTRIBUTE_OFFLINE)) != 0) {
    return {};
  }
  HANDLE file = ::CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ,
                              nullptr, OPEN_EXISTING,
                              FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
  if (file == INVALID_HANDLE_VALUE) return {};
  const std::unique_ptr<void, decltype(&::CloseHandle)> handle(file,
                                                              &::CloseHandle);
  LARGE_INTEGER size{};
  if (::GetFileType(file) != FILE_TYPE_DISK || !::GetFileSizeEx(file, &size) ||
      size.QuadPart <= 0 || static_cast<ULONGLONG>(size.QuadPart) > budget) {
    return {};
  }
  Bytes bytes(static_cast<size_t>(size.QuadPart));
  DWORD count = 0;
  if (!::ReadFile(file, bytes.data(), static_cast<DWORD>(bytes.size()), &count,
                  nullptr) || count != bytes.size() ||
      !HasImageHeader(bytes.data(), bytes.size())) {
    return {};
  }
  return bytes;
}

Bytes ReadEncodedImage() {
  for (const wchar_t* name : {L"PNG", L"image/png", L"JFIF", L"JPEG",
                              L"image/jpeg", L"GIF", L"image/gif", L"WebP",
                              L"image/webp"}) {
    const UINT format = ::RegisterClipboardFormatW(name);
    if (!format || !::IsClipboardFormatAvailable(format)) continue;
    const auto block = static_cast<HGLOBAL>(::GetClipboardData(format));
    const SIZE_T size = block ? ::GlobalSize(block) : 0;
    if (!size || size > kMaxBytes) continue;
    const auto* data = static_cast<const BYTE*>(::GlobalLock(block));
    if (!data) continue;
    Bytes original;
    if (HasImageHeader(data, size)) {
      // GlobalSize can include allocator padding. A WebP payload may itself
      // end in zero bytes, so respect the RIFF length including chunk padding.
      size_t length = size;
      if (std::memcmp(data, "RIFF", 4) == 0) {
        DWORD payload = 0;
        std::memcpy(&payload, data + 4, sizeof(payload));
        if (payload <= size - 8) length = static_cast<size_t>(payload) + 8;
      } else {
        while (length > 0 && data[length - 1] == 0) --length;
      }
      original.assign(data, data + length);
    }
    ::GlobalUnlock(block);
    if (!original.empty()) return original;
  }
  return {};
}

ComPtr<IWICBitmap> ReadSystemBitmap(IWICImagingFactory* factory) {
  // Windows synthesizes CF_BITMAP from CF_DIB and CF_DIBV5. The clipboard
  // owns this handle. WIC creates an independent source before we close it.
  const auto bitmap = static_cast<HBITMAP>(::GetClipboardData(CF_BITMAP));
  BITMAP bounds{};
  if (!bitmap || !::GetObjectW(bitmap, static_cast<int>(sizeof(bounds)), &bounds) ||
      bounds.bmWidth <= 0 || bounds.bmHeight <= 0 || bounds.bmWidth > 16384 ||
      bounds.bmHeight > 16384 || bounds.bmWidth > 32000000 / bounds.bmHeight) {
    return {};
  }
  ComPtr<IWICBitmap> source;
  if (FAILED(factory->CreateBitmapFromHBITMAP(
          bitmap, nullptr, WICBitmapUseAlpha, source.GetAddressOf()))) {
    return {};
  }
  return source;
}

bool HasNonZeroAlpha(IWICBitmap* bitmap) {
  UINT width = 0;
  UINT height = 0;
  if (FAILED(bitmap->GetSize(&width, &height)) || width == 0 || height == 0) {
    return false;
  }
  WICRect rect{0, 0, static_cast<INT>(width), static_cast<INT>(height)};
  ComPtr<IWICBitmapLock> lock;
  if (FAILED(bitmap->Lock(&rect, WICBitmapLockRead, lock.GetAddressOf()))) {
    return false;
  }
  UINT stride = 0;
  UINT buffer_size = 0;
  BYTE* data = nullptr;
  if (FAILED(lock->GetStride(&stride)) ||
      FAILED(lock->GetDataPointer(&buffer_size, &data)) || data == nullptr) {
    return false;
  }
  const size_t row_bytes = static_cast<size_t>(width) * 4u;
  if (stride < row_bytes) return false;
  for (UINT y = 0; y < height; ++y) {
    const BYTE* row = data + static_cast<size_t>(y) * stride;
    if (static_cast<size_t>(y) * stride + row_bytes > buffer_size) {
      return false;
    }
    for (UINT x = 0; x < width; ++x) {
      if (row[static_cast<size_t>(x) * 4u + 3u] != 0) {
        return true;
      }
    }
  }
  return false;
}

Bytes EncodePng(IWICImagingFactory* factory, IWICBitmap* bitmap) {
  ComPtr<IWICStream> stream;
  ComPtr<IWICBitmapEncoder> encoder;
  ComPtr<IWICBitmapFrameEncode> frame;
  ComPtr<IWICBitmapSource> converted;
  WICPixelFormatGUID source_format{};
  WICPixelFormatGUID format = GUID_WICPixelFormat24bppBGR;
  if (SUCCEEDED(bitmap->GetPixelFormat(&source_format)) &&
      (source_format == GUID_WICPixelFormat32bppBGRA ||
       source_format == GUID_WICPixelFormat32bppPBGRA ||
       source_format == GUID_WICPixelFormat32bppRGBA ||
       source_format == GUID_WICPixelFormat32bppPRGBA) &&
      HasNonZeroAlpha(bitmap)) {
    format = GUID_WICPixelFormat32bppBGRA;
  }
  UINT width = 0;
  UINT height = 0;
  // A fixed-capacity stream bounds even a poorly compressible bitmap.
  Bytes bytes(kMaxBytes);
  if (FAILED(bitmap->GetSize(&width, &height)) ||
      FAILED(factory->CreateStream(stream.GetAddressOf())) ||
      FAILED(stream->InitializeFromMemory(bytes.data(),
                                          static_cast<DWORD>(bytes.size()))) ||
      FAILED(factory->CreateEncoder(GUID_ContainerFormatPng, nullptr,
                                    encoder.GetAddressOf())) ||
      FAILED(encoder->Initialize(stream.Get(), WICBitmapEncoderNoCache)) ||
      FAILED(encoder->CreateNewFrame(frame.GetAddressOf(), nullptr)) ||
      FAILED(frame->Initialize(nullptr)) || FAILED(frame->SetSize(width, height)) ||
      FAILED(frame->SetPixelFormat(&format)) ||
      FAILED(::WICConvertBitmapSource(format, bitmap, converted.GetAddressOf())) ||
      FAILED(frame->WriteSource(converted.Get(), nullptr)) ||
      FAILED(frame->Commit()) || FAILED(encoder->Commit())) {
    return {};
  }
  LARGE_INTEGER offset{};
  ULARGE_INTEGER end{};
  if (FAILED(stream->Seek(offset, STREAM_SEEK_CUR, &end)) || !end.QuadPart ||
      end.QuadPart > bytes.size()) {
    return {};
  }
  bytes.resize(static_cast<size_t>(end.QuadPart));
  return bytes;
}

}  // namespace

std::vector<std::vector<uint8_t>> ReadImagesFromClipboard(HWND owner) {
  if (!owner || !::OpenClipboard(owner)) return {};
  std::vector<std::wstring> files;
  Bytes original;
  ComPtr<IWICImagingFactory> factory;
  ComPtr<IWICBitmap> bitmap;
  const auto drop = static_cast<HDROP>(::GetClipboardData(CF_HDROP));
  if (drop) {
    const UINT count = std::min(::DragQueryFileW(drop, 0xffffffffu, nullptr, 0),
                                128u);
    for (UINT i = 0; i < count; ++i) {
      const UINT length = ::DragQueryFileW(drop, i, nullptr, 0);
      if (!length || length > 32767) continue;
      std::wstring path(static_cast<size_t>(length) + 1, L'\0');
      if (::DragQueryFileW(drop, i, path.data(), length + 1) != length) continue;
      path.resize(length);
      files.emplace_back(std::move(path));
    }
  }
  if (files.empty()) {
    original = ReadEncodedImage();
    if (original.empty() && ::IsClipboardFormatAvailable(CF_BITMAP) &&
        SUCCEEDED(::CoCreateInstance(CLSID_WICImagingFactory, nullptr,
                                     CLSCTX_INPROC_SERVER,
                                     IID_PPV_ARGS(factory.GetAddressOf())))) {
      bitmap = ReadSystemBitmap(factory.Get());
    }
  }
  ::CloseClipboard();

  std::vector<Bytes> images;
  size_t remaining = kTotalBytes;
  for (const auto& path : files) {
    if (images.size() == kMaxImages || remaining == 0) break;
    auto data = ReadImageFile(path, std::min(kMaxBytes, remaining));
    if (data.empty()) continue;
    remaining -= data.size();
    images.emplace_back(std::move(data));
  }
  if (bitmap) original = EncodePng(factory.Get(), bitmap.Get());
  if (!original.empty()) images.emplace_back(std::move(original));
  return images;
}

bool CopyPngToClipboard(HWND owner, const std::vector<uint8_t>& png) {
  if (!owner || png.empty() || png.size() > std::numeric_limits<DWORD>::max()) {
    return false;
  }
  const UINT png_format = ::RegisterClipboardFormatW(L"PNG");
  if (!png_format) return false;

  // Keep the original bytes (including NovelAI metadata) and offer a bitmap
  // to editors that only understand the standard Windows clipboard formats.
  auto encoded = Allocate(png.size());
  if (!encoded) return false;
  auto* bytes = static_cast<BYTE*>(::GlobalLock(encoded.get()));
  if (!bytes) return false;
  std::memcpy(bytes, png.data(), png.size());
  ::GlobalUnlock(encoded.get());

  ComPtr<IWICImagingFactory> factory;
  ComPtr<IWICStream> stream;
  ComPtr<IWICBitmapDecoder> decoder;
  ComPtr<IWICBitmapFrameDecode> frame;
  ComPtr<IWICBitmapSource> bitmap;
  UINT width = 0;
  UINT height = 0;
  // WIC's memory stream takes a non-const address, but the decoder only reads.
  if (FAILED(::CoCreateInstance(CLSID_WICImagingFactory, nullptr,
                                CLSCTX_INPROC_SERVER,
                                IID_PPV_ARGS(factory.GetAddressOf()))) ||
      FAILED(factory->CreateStream(stream.GetAddressOf())) ||
      FAILED(stream->InitializeFromMemory(const_cast<BYTE*>(png.data()),
                                          static_cast<DWORD>(png.size()))) ||
      FAILED(factory->CreateDecoderFromStream(stream.Get(), nullptr,
                                              WICDecodeMetadataCacheOnDemand,
                                              decoder.GetAddressOf())) ||
      FAILED(decoder->GetFrame(0, frame.GetAddressOf())) ||
      FAILED(::WICConvertBitmapSource(GUID_WICPixelFormat32bppBGRA, frame.Get(),
                                      bitmap.GetAddressOf())) ||
      FAILED(bitmap->GetSize(&width, &height)) || width == 0 || height == 0 ||
      width > std::numeric_limits<UINT>::max() / 4 / height) {
    return false;
  }

  const UINT stride = width * 4;
  const UINT pixels_size = stride * height;
  auto dib = Allocate(sizeof(BITMAPV5HEADER) + pixels_size);
  if (!dib) return false;
  auto* header = static_cast<BITMAPV5HEADER*>(::GlobalLock(dib.get()));
  if (!header) return false;
  *header = {};
  header->bV5Size = sizeof(BITMAPV5HEADER);
  header->bV5Width = static_cast<LONG>(width);
  header->bV5Height = -static_cast<LONG>(height);  // WIC rows run top to bottom.
  header->bV5Planes = 1;
  header->bV5BitCount = 32;
  header->bV5Compression = BI_BITFIELDS;
  header->bV5SizeImage = pixels_size;
  header->bV5RedMask = 0x00ff0000;
  header->bV5GreenMask = 0x0000ff00;
  header->bV5BlueMask = 0x000000ff;
  header->bV5AlphaMask = 0xff000000;
  header->bV5CSType = LCS_sRGB;
  header->bV5Intent = LCS_GM_IMAGES;
  const HRESULT copied = bitmap->CopyPixels(
      nullptr, stride, pixels_size, reinterpret_cast<BYTE*>(header + 1));
  ::GlobalUnlock(dib.get());

  // Finish decoding before touching the user's previous clipboard.
  if (FAILED(copied) || !::OpenClipboard(owner)) return false;
  const bool ok = ::EmptyClipboard() && Publish(png_format, encoded) &&
                  Publish(CF_DIBV5, dib);
  ::CloseClipboard();
  return ok;
}
