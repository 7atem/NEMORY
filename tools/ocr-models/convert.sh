#!/usr/bin/env bash
# Reproducibly converts PaddleOCR's official PP-OCRv5 models (Apache-2.0) to ONNX for the
# Android Arabic OCR pass. Sources are pinned by SHA-256; run by .github/workflows/ocr-models.yml.
set -euo pipefail
OUT="${1:-out}"
mkdir -p "$OUT" work
fetch() { # repo file sha256 dest
  curl -fsSL -o "$4" "https://huggingface.co/PaddlePaddle/$1/resolve/main/$2"
  if [ -n "$3" ]; then echo "$3  $4" | sha256sum -c -; fi
}
for m in det rec; do mkdir -p "work/$m"; done
fetch PP-OCRv5_mobile_det inference.pdiparams afa1820cb16c1fd0dad589d0f8b389139061c1ef6d68019685fd07be997dda5b work/det/inference.pdiparams
fetch PP-OCRv5_mobile_det inference.json "" work/det/inference.json
fetch arabic_PP-OCRv5_mobile_rec inference.pdiparams 4b4271fd1dd89a40b2056e1a42e58de7c0df2fdcf1a97ca9a8916d7ec45f9143 work/rec/inference.pdiparams
fetch arabic_PP-OCRv5_mobile_rec inference.json "" work/rec/inference.json
fetch arabic_PP-OCRv5_mobile_rec inference.yml "" work/rec/inference.yml
for m in det rec; do
  paddle2onnx --model_dir "work/$m" --model_filename inference.json \
    --params_filename inference.pdiparams --save_file "$OUT/ppocrv5_$m.onnx" --opset_version 14
done
mv "$OUT/ppocrv5_rec.onnx" "$OUT/ppocrv5_arabic_rec.onnx"
# Character dictionary, one entry per line, in model index order (index 0 is the CTC blank).
python3 - "$OUT" <<'PY'
import sys, yaml
cfg = yaml.safe_load(open("work/rec/inference.yml", encoding="utf-8"))
chars = cfg["PostProcess"]["character_dict"]
with open(f"{sys.argv[1]}/ppocrv5_arabic_dict.txt", "w", encoding="utf-8") as f:
    for c in chars:
        f.write(f"{c}\n")
print("dictionary entries:", len(chars))
PY
python3 - "$OUT" <<'PY'
import sys, onnx
for name in ["ppocrv5_det.onnx", "ppocrv5_arabic_rec.onnx"]:
    m = onnx.load(f"{sys.argv[1]}/{name}")
    onnx.checker.check_model(m)
    io = lambda vs: [(v.name, [d.dim_param or d.dim_value for d in v.type.tensor_type.shape.dim]) for v in vs]
    print(name, "inputs", io(m.graph.input), "outputs", io(m.graph.output))
PY
(cd "$OUT" && sha256sum * > SHA256SUMS && cat SHA256SUMS)
