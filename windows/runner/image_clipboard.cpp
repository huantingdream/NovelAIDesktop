#include "image_clipboard.h"

#include <wincodec.h>
#include <wrl/client.h>

#include <cstring>
#include <limits>
#include <memory>
#include <type_traits>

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

}  // namespace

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
