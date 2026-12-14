# Arabic OCR models

PaddleOCR PP-OCRv5 text detector and Arabic text recognizer, converted to ONNX by `tools/ocr-models/convert.sh` (CI workflow `ocr-models.yml`). Licensed Apache-2.0 by PaddlePaddle; see `NOTICE`.

| File | Source | SHA-256 |
|---|---|---|
| `ppocrv5_det.onnx` | huggingface.co/PaddlePaddle/PP-OCRv5_mobile_det (params `afa1820c…`) | `d5de5df358366210d16419b9636a2fc1efa5d7a20688f38a7869ec7b1a4f4f7d` |
| `ppocrv5_arabic_rec.onnx` | huggingface.co/PaddlePaddle/arabic_PP-OCRv5_mobile_rec (params `4b4271fd…`) | `55841e0f5adc377112e11718855b81039468d8f8580248262be61fc8887d11a2` |
| `ppocrv5_arabic_dict.txt` | `PostProcess.character_dict` of the recognizer's `inference.yml` | `7f92f7dbb9b75a4787a83bfb4f6d14a8ab515525130c9d40a9036f61cf6999e9` |

The recognizer emits 749 classes: index 0 is the CTC blank, 1–747 are the dictionary lines in order, and 748 is a space. It reads Arabic in visual order; `ArabicOcrPostProcess.toLogicalOrder` restores reading order, as PaddleOCR does for Arabic.
