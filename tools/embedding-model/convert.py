"""Builds Nemory's on-device multilingual text embedding table and compares it with the
current English-only model on a small bilingual retrieval set.

Source: sentence-transformers/static-similarity-mrl-multilingual-v1 (Apache-2.0), a static
(lookup-table) embedding model trained with Matryoshka loss. The table is truncated to the
first DIM dimensions (the app's vector index size) and quantized to int8 with one float scale
per token. Output files go to the directory given as the first argument.
"""
import hashlib, json, struct, sys
import numpy as np
from huggingface_hub import hf_hub_download
from safetensors.numpy import load_file

REPO = "sentence-transformers/static-similarity-mrl-multilingual-v1"
REVISION = "main"
WEIGHTS_SHA256 = "8245ab78ee71dded845a82d2270fcb9e785b29dad0e1619f69d5390c47d9ba00"
DIM = 100
out = sys.argv[1]

weights_path = hf_hub_download(REPO, "0_StaticEmbedding/model.safetensors", revision=REVISION)
assert hashlib.sha256(open(weights_path, "rb").read()).hexdigest() == WEIGHTS_SHA256, "weights hash mismatch"
tokenizer_path = hf_hub_download(REPO, "0_StaticEmbedding/tokenizer.json", revision=REVISION)
tok = json.load(open(tokenizer_path, encoding="utf-8"))
print("normalizer:", json.dumps(tok["normalizer"])[:300])
print("pre_tokenizer:", json.dumps(tok["pre_tokenizer"])[:200])
print("model:", tok["model"]["type"], {k: v for k, v in tok["model"].items() if k != "vocab"})

table = next(iter(load_file(weights_path).values())).astype(np.float32)
print("table", table.shape)
vocab = tok["model"]["vocab"]
assert len(vocab) == table.shape[0], (len(vocab), table.shape)
truncated = table[:, :DIM]
scale = np.abs(truncated).max(axis=1) / 127.0
scale[scale == 0] = 1.0
q = np.clip(np.round(truncated / scale[:, None]), -127, 127).astype(np.int8)

# Binary layout (little endian): magic "NEMB", version 1, rows, dim, then per row: float32 scale, dim int8.
with open(f"{out}/multilingual_static_{DIM}.bin", "wb") as f:
    f.write(b"NEMB"); f.write(struct.pack("<iii", 1, q.shape[0], DIM))
    for i in range(q.shape[0]):
        f.write(struct.pack("<f", float(scale[i]))); f.write(q[i].tobytes())
id_to_token = sorted(vocab.items(), key=lambda kv: kv[1])
with open(f"{out}/multilingual_static_vocab.txt", "w", encoding="utf-8") as f:
    for token, idx in id_to_token:
        assert "\n" not in token
        f.write(token + "\n")

# Reference embeddings from the dequantized table via the real tokenizer, for the app's unit test.
from tokenizers import Tokenizer
tk = Tokenizer.from_file(tokenizer_path)
deq = q.astype(np.float32) * scale[:, None]
def embed(text, mat):
    ids = tk.encode(text, add_special_tokens=False).ids
    if not ids: return np.zeros(mat.shape[1], np.float32), ids
    v = mat[ids].mean(axis=0); n = np.linalg.norm(v)
    return (v / n if n else v), ids
samples = ["Electricity bill November AED 240", "فاتورة كهرباء شهر نوفمبر", "Passport renewal", "وصفة طبية من الصيدلية", "Ünïcödé café!"]
refs = []
for s in samples:
    v, ids = embed(s, deq)
    refs.append({"text": s, "ids": ids, "vector": [round(float(x), 6) for x in v]})
json.dump(refs, open(f"{out}/reference_embeddings.json", "w", encoding="utf-8"), ensure_ascii=False, indent=1)

# Bilingual retrieval check: each query must find its document. Compared with the current model.
docs = {
 "dewa": "DEWA electricity and water bill, November 2026, amount due AED 240.50",
 "dewa_ar": "فاتورة هيئة كهرباء ومياه دبي لشهر نوفمبر، المبلغ المستحق 240 درهم",
 "passport": "Passport of the United Arab Emirates, date of expiry 12/03/2027",
 "passport_ar": "جواز سفر دولة الإمارات العربية المتحدة، تاريخ الانتهاء 2027",
 "rx": "Prescription: Amoxicillin 500 mg, three times daily for 7 days, Aster Pharmacy",
 "rx_ar": "وصفة طبية: أموكسيسيلين 500 ملغ ثلاث مرات يوميا لمدة سبعة أيام",
 "flight": "Emirates boarding pass EK 001 Dubai to London Heathrow, seat 32A",
 "flight_ar": "بطاقة صعود طيران الإمارات من دبي إلى لندن، المقعد 32A",
 "lease": "Tenancy contract for apartment 1204, Marina, annual rent AED 95,000",
 "lease_ar": "عقد إيجار شقة 1204 في المارينا، الإيجار السنوي 95000 درهم",
 "insurance": "Car insurance policy, comprehensive cover, valid until June 2027",
 "insurance_ar": "وثيقة تأمين سيارة شامل سارية حتى يونيو 2027",
}
queries = [
 ("electricity bill", {"dewa", "dewa_ar"}), ("فاتورة الكهرباء", {"dewa", "dewa_ar"}),
 ("when does my passport expire", {"passport", "passport_ar"}), ("جواز السفر", {"passport", "passport_ar"}),
 ("antibiotic prescription", {"rx", "rx_ar"}), ("الوصفة الطبية", {"rx", "rx_ar"}),
 ("flight to London", {"flight", "flight_ar"}), ("رحلة إلى لندن", {"flight", "flight_ar"}),
 ("rent contract", {"lease", "lease_ar"}), ("عقد الإيجار", {"lease", "lease_ar"}),
 ("car insurance", {"insurance", "insurance_ar"}), ("تأمين السيارة", {"insurance", "insurance_ar"}),
]
def evaluate(name, encode):
    keys = list(docs); D = np.stack([encode(docs[k]) for k in keys]); hits = 0; mrr = 0.0
    for qtext, wanted in queries:
        order = np.argsort(-(D @ encode(qtext)))
        rank = next(i for i, j in enumerate(order) if keys[j] in wanted)
        hits += rank == 0; mrr += 1 / (rank + 1)
        print(f"  {name:12s} rank {rank + 1:2d}  {qtext}")
    print(f"{name}: top-1 {hits}/{len(queries)}, MRR {mrr / len(queries):.3f}")
evaluate("multilingual", lambda t: embed(t, deq)[0])
try:
    from mediapipe.tasks.python import text as mp_text
    from mediapipe.tasks.python.core.base_options import BaseOptions
    emb = mp_text.TextEmbedder.create_from_options(mp_text.TextEmbedderOptions(
        base_options=BaseOptions(model_asset_path="core/ai/embeddings/src/main/assets/universal_sentence_encoder.tflite"), l2_normalize=True))
    evaluate("current-USE", lambda t: np.array(emb.embed(t).embeddings[0].embedding, np.float32))
except Exception as e:
    print("USE baseline unavailable:", e)
