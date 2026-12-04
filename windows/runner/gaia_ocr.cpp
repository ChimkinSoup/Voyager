#include "gaia_ocr.h"

#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Globalization.h>
#include <winrt/Windows.Graphics.Imaging.h>
#include <winrt/Windows.Media.Ocr.h>
#include <winrt/Windows.Storage.Streams.h>
#include <winrt/Windows.Storage.h>

#include <algorithm>
#include <cstdlib>
#include <cstring>
#include <string>
#include <thread>

namespace {

using winrt::Windows::Graphics::Imaging::BitmapAlphaMode;
using winrt::Windows::Graphics::Imaging::BitmapDecoder;
using winrt::Windows::Graphics::Imaging::BitmapPixelFormat;
using winrt::Windows::Graphics::Imaging::BitmapTransform;
using winrt::Windows::Graphics::Imaging::ColorManagementMode;
using winrt::Windows::Graphics::Imaging::ExifOrientationMode;
using winrt::Windows::Graphics::Imaging::SoftwareBitmap;
using winrt::Windows::Media::Ocr::OcrEngine;
using winrt::Windows::Storage::StorageFile;
using winrt::Windows::Storage::Streams::Buffer;

void AppendPass(const OcrEngine& engine, const SoftwareBitmap& bitmap,
                int pass, std::string& out) {
  const auto result = engine.RecognizeAsync(bitmap).get();
  for (const auto& line : result.Lines()) {
    float left = 0, top = 0, right = 0, bottom = 0;
    std::string words;
    for (const auto& word : line.Words()) {
      const auto box = word.BoundingRect();
      const bool first = words.empty();
      left = first ? box.X : (std::min)(left, box.X);
      top = first ? box.Y : (std::min)(top, box.Y);
      right = (std::max)(right, box.X + box.Width);
      bottom = (std::max)(bottom, box.Y + box.Height);
      if (!first) words += ' ';
      words += winrt::to_string(word.Text());
    }
    if (words.empty()) continue;
    for (const int value :
         {pass, static_cast<int>(left), static_cast<int>(top),
          static_cast<int>(right), static_cast<int>(bottom)}) {
      out += std::to_string(value) + '\t';
    }
    out += words + '\n';
  }
}

std::string ReadText(const std::wstring& path) {
  // Null without an OCR language installed.
  const auto engine = OcrEngine::TryCreateFromUserProfileLanguages();
  if (!engine) return {};
  const auto file = StorageFile::GetFileFromPathAsync(path).get();
  const auto decoder =
      BitmapDecoder::CreateAsync(file.OpenReadAsync().get()).get();
  const auto bitmap =
      decoder
          .GetSoftwareBitmapAsync(BitmapPixelFormat::Bgra8,
                                  BitmapAlphaMode::Ignore, BitmapTransform(),
                                  ExifOrientationMode::RespectExifOrientation,
                                  ColorManagementMode::DoNotColorManage)
          .get();
  std::string out;
  AppendPass(engine, bitmap, 0, out);

  const uint32_t size = 4u * bitmap.PixelWidth() * bitmap.PixelHeight();
  Buffer pixels(size);
  pixels.Length(size);
  bitmap.CopyToBuffer(pixels);
  uint8_t* bytes = pixels.data();
  for (uint32_t i = 0; i < size; i++) {
    if (i % 4 != 3) bytes[i] = static_cast<uint8_t>(255 - bytes[i]);
  }
  AppendPass(engine,
             SoftwareBitmap::CreateCopyFromBuffer(
                 pixels, BitmapPixelFormat::Bgra8, bitmap.PixelWidth(),
                 bitmap.PixelHeight(), BitmapAlphaMode::Ignore),
             1, out);
  return out;
}

}  // namespace

char* GaiaReadImageText(const wchar_t* path) {
  std::string text;
  // A thread of its own: the caller's may be in an apartment that can't wait
  // on WinRT.
  std::thread([&text, path = std::wstring(path)] {
    winrt::init_apartment();
    try {
      text = ReadText(path);
    } catch (...) {
      // Not an image Windows decodes, or too large for its OCR.
    }
    winrt::uninit_apartment();
  }).join();
  char* copy = static_cast<char*>(std::malloc(text.size() + 1));
  if (copy) std::memcpy(copy, text.c_str(), text.size() + 1);
  return copy;
}

void GaiaFreeImageText(char* text) { std::free(text); }
