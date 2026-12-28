import Foundation
import ImageIO
import UniformTypeIdentifiers

#if os(macOS)
import AppKit
import FlutterMacOS
#else
import Flutter
import UIKit
#endif

/// One instance per explicit paste. Resolve one item at a time so the clipboard
/// order is preserved and the next read never exceeds the remaining budget.
@MainActor
final class ImageClipboardReader {
  nonisolated private static let originals: Set<String> = [
    "public.png", "public.jpeg", "com.compuserve.gif", "org.webmproject.webp",
  ]
  nonisolated private static let bitmaps: Set<String> = [
    "public.tiff", "com.microsoft.bmp", "public.heic", "public.heif", "public.image",
  ]
  nonisolated private static let fileTypes: Set<String> = ["png", "jpeg", "jpg", "gif", "webp"]
  private let result: FlutterResult
  private var images: [FlutterStandardTypedData] = []
  private var remaining = 96 * 1024 * 1024
  private var index = 0
  #if os(macOS)
  private let items: [NSPasteboardItem]
  #else
  private let items: [NSItemProvider]
  #endif

  @MainActor
  private init(result: @escaping FlutterResult) {
    self.result = result
    #if os(macOS)
    items = Array((NSPasteboard.general.pasteboardItems ?? []).prefix(128))
    #else
    items = Array(UIPasteboard.general.itemProviders.prefix(128))
    #endif
  }

  nonisolated static func read(result: @escaping FlutterResult) {
    DispatchQueue.main.async {
      ImageClipboardReader(result: result).next()
    }
  }

  @MainActor
  private func next() {
    guard index < items.count, images.count < 16, remaining > 0 else {
      result(images)
      return
    }
    let item = items[index]
    index += 1
    let limit = min(remaining, 32 * 1024 * 1024)
    #if os(macOS)
    // AppKit pasteboard objects stay on the main thread. Only a typed file
    // item can supply a local URL. Never inspect plain text or public.url.
    if item.types.contains(.fileURL), let raw = item.string(forType: .fileURL),
       let url = URL(string: raw), url.isFileURL {
      DispatchQueue.global(qos: .userInitiated).async {
        self.complete(Self.readFile(url, limit: limit, copiedFile: true))
      }
      return
    }
    guard let type = Self.imageType(item.types.map { $0.rawValue }),
          let matching = item.types.first(where: { $0.rawValue == type }),
          let data = item.data(forType: matching) else {
      complete(nil)
      return
    }
    DispatchQueue.global(qos: .userInitiated).async {
      self.complete(Self.checked(data, limit: limit, convertBitmap: true))
    }
    #else
    let types = item.registeredTypeIdentifiers
    if let type = Self.imageType(types) {
      // Files may vend a temporary representation that is valid only for the
      // duration of the callback. Consume it before returning to the provider.
      item.loadFileRepresentation(forTypeIdentifier: type) { url, _ in
        if let url = url {
          self.complete(Self.readFile(url, limit: limit, copiedFile: false))
        } else {
          item.loadDataRepresentation(forTypeIdentifier: type) { data, _ in
            self.complete(data.flatMap { Self.checked($0, limit: limit, convertBitmap: true) })
          }
        }
      }
    } else if types.contains(UTType.fileURL.identifier) {
      item.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { value, _ in
        var url = value as? URL
        if let raw = value as? Data {
          url = URL(dataRepresentation: raw, relativeTo: nil)
        }
        self.complete(url.flatMap { Self.readFile($0, limit: limit, copiedFile: true) })
      }
    } else {
      complete(nil)
    }
    #endif
  }

  nonisolated private func complete(_ data: Data?) {
    DispatchQueue.main.async {
      if let data = data, data.count <= self.remaining {
        self.images.append(FlutterStandardTypedData(bytes: data))
        self.remaining -= data.count
      }
      self.next()
    }
  }

  nonisolated private static func imageType(_ types: [String]) -> String? {
    types.first(where: originals.contains) ?? types.first(where: bitmaps.contains)
  }

  nonisolated private static func readFile(_ url: URL, limit: Int, copiedFile: Bool) -> Data? {
    guard url.isFileURL, url.path.hasPrefix("/"),
          (url.host ?? "").isEmpty || url.host == "localhost",
          !copiedFile || fileTypes.contains(url.pathExtension.lowercased()) else { return nil }
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    #if os(macOS)
    guard (try? url.resourceValues(forKeys: [.volumeIsLocalKey]))?.volumeIsLocal == true else {
      return nil
    }
    #endif
    guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey,
                                                       .fileSizeKey]),
          info.isRegularFile == true, info.isSymbolicLink != true,
          let size = info.fileSize, size > 0, size <= limit,
          let file = try? FileHandle(forReadingFrom: url) else { return nil }
    defer { try? file.close() }
    guard let data = try? file.read(upToCount: size + 1), data.count == size else { return nil }
    return checked(data, limit: limit, convertBitmap: !copiedFile)
  }

  nonisolated private static func checked(_ data: Data, limit: Int, convertBitmap: Bool) -> Data? {
    // ImageIO inspects the header before conversion, without decoding a
    // full-resolution bitmap for an encoded image that can be passed through.
    let options = [kCGImageSourceShouldCache: false] as CFDictionary
    guard !data.isEmpty, data.count <= limit,
          let source = CGImageSourceCreateWithData(data as CFData, options),
          let rawType = CGImageSourceGetType(source),
          let info = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
          let width = (info[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
          let height = (info[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
          (1...16384).contains(width), (1...16384).contains(height),
          width * height <= 32_000_000 else { return nil }
    let type = rawType as String
    if originals.contains(type) { return data }
    guard convertBitmap, bitmaps.contains(type) else { return nil }
    let decode: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: max(width, height),
    ]
    let buffer = NSMutableData()
    guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, decode as CFDictionary),
          let destination = CGImageDestinationCreateWithData(
            buffer as CFMutableData, UTType.png.identifier as CFString, 1, nil
          ) else { return nil }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination), buffer.length <= limit else { return nil }
    return buffer as Data
  }
}
