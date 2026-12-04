#ifndef RUNNER_GAIA_OCR_H_
#define RUNNER_GAIA_OCR_H_

// The text in the image at |path|, as Windows' own OCR reads it on this
// device, looked up by Dart over FFI (gaia_ocr.dart). It's read twice, the
// second time with its colours inverted, which reads some light-on-dark text
// better. One UTF-8 line for each line of text: the pass (0 or 1), its left,
// top, right and bottom in pixels, and its words, separated by tabs, with
// spaces between the words. Empty when it can't be read. Blocks; free it with
// GaiaFreeImageText.
extern "C" __declspec(dllexport) char* GaiaReadImageText(const wchar_t* path);

extern "C" __declspec(dllexport) void GaiaFreeImageText(char* text);

#endif  // RUNNER_GAIA_OCR_H_
