# Research: инвентаризация артефактов Qwen4-35B-A3B

Дата: 2026-12-05. Только метаданные (HF API, LFS pointer-файлы, README); скачиваний весов не было.
Размеры в байтах (API) и GB = 10⁹ байт. SHA-256 — из LFS pointer-файлов репо (xet-репо:
`resolve`/git-blob возвращает именно pointer с `oid sha256:`; сверено с полем `lfs.oid`
tree-API — совпадает по всем файлам).

## Вопрос

(Из тикета 04) Полный список скачиваемых артефактов Qwen4-35B-A3B и их соответствие
классам NVFP4 / Q4 / Q6 / Q8: unsloth-GGUF (файлы, SHA, MTP/engram/vision),
NVFP4-артефакты и их формальный формат, official-repo (safetensors, лицензия,
токенайзер), таблица класс → файлы с оценкой влезания в 2×16 ГиБ VRAM + 59 ГиБ RAM
(engram offload), URL+SHA для скачивания.

## Находки

### 1. unsloth/Qwen4-35B-A3B-GGUF (Dynamic v3.1)

**Структура.** Каждый квант — ровно **два файла** (unsloth/engram README: *«Every
quant in this repo is two files, and the second one (`-00002-of-00002.gguf`) holds
only this table»*). Таблица = n-gram-вложение («engram») `per_layer_token_embd.weight`
— 128 × 160 003 584 = 20,5 млрд значений (unsloth/engram README). Это и есть «both
files» из гайдов: файл 1 = веса модели (в т.ч. MTP-головка), файл 2 = engram-таблица.
Точность файла 2 фиксирована классом: IQ4_NL (11,52 GB) — для 1–4-битных; Q5_1
(15,36 GB) — для 5-битных; Q8_0 (21,76 GB) — для 6/8-битных (unsloth/engram README,
таблица «Which file is the table»).

**MTP — вшит** во все кванты (unsloth docs: *«We embed the MTP (optional) in all
quants»*; *«Every Qwen4 GGUF includes the MTP head, so there is no separate MTP file
and no -md flag»*). Точность MTP-головки зависит от класса (unsloth docs):
1–3-бит → Q4_K (0,49 GB), 4-бит → Q5_K (0,59), 5-бит → Q6_K (0,71), 6-бит → Q8_0 (0,92),
8-бит → BF16 (1,72). В репо лежит и отдельный `MTP/mtp-Qwen4-35B-A3B-Q8_0.gguf`
(2,0 GB) — в docs он не используется (MTP и так вшит); вероятно, запас для
сборок без встроенного MTP (проверить при тестировании).

**Vision-проектор — отдельный файл**, три варианта (unsloth docs: *«The vision
projector ships as mmproj-BF16.gguf, mmproj-F16.gguf and mmproj-F32.gguf»*).

**Engram-swap.** Папка `engram/` — те же таблицы другими точностями (BF16 40,96 /
Q8_0 21,76 / Q5_1 15,36 / IQ4_NL 11,52 GB) + `set_split.py` (проставляет split-заголовок
для ручной подмены); в llama.cpp таблица грузится через `--ple` (PR ggml-org/llama.cpp#31185,
Qwen4-поддержка — PR ggml-org/llama.cpp#33626) либо `-ot per_layer_token_embd=CPU`
offload-ит таблицу в системную RAM (unsloth/engram README). Без таблицы (файл 2)
квант не стартует, если не подан `--ple` (unsloth/engram README).

**Полный список файлов** (50 LFS-файлов + README/LICENSE/set_split.py):

| Файл | Квант/роль | Размер (байт) | GB | SHA-256 |
|---|---|---|---|---|
| UD-IQ4_XS/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf | Q4 (IQ4_XS), веса+MTP | 20 516 282 464 | 20,5 | `513d029c8c267ee07c9d6742dd9958629bb73d4046604524ce3a6734b813120c` |
| UD-IQ4_XS/...-00002-of-00002.gguf | Q4, engram IQ4_NL | 11 520 258 240 | 11,5 | `419b93856e79a6f2338160d98d3b6b75042c57786af92c3010405b7b808dc4b4` |
| UD-IQ4_NL/...-00001 | Q4 (IQ4_NL), веса+MTP | 21 581 766 752 | 21,6 | `0a424f33976fab7bd827b2234482eb53e1b330bda3fc8a9c2d0fdb0c8c67c71b` |
| UD-IQ4_NL/...-00002 | Q4, engram IQ4_NL | 11 520 258 240 | 11,5 | `419b9385...` (как выше) |
| UD-Q4_K_S/...-00001 | Q4 (Q4_K_S), веса+MTP | 22 655 508 576 | 22,7 | `2c7ff82385a3c49321cc38c45f9f69b637d896237ee9d8111c3dbe7b6c5e79df` |
| UD-Q4_K_S/...-00002 | Q4, engram IQ4_NL | 11 520 258 240 | 11,5 | `419b9385...` |
| UD-Q4_K_M/...-00001 | Q4 (Q4_K_M), веса+MTP | 23 664 328 800 | 23,7 | `e726deb276e49404c7f4c9f9b095755f658504fc7a2debd81c23f50be45f7d76` |
| UD-Q4_K_M/...-00002 | Q4, engram IQ4_NL | 11 520 258 240 | 11,5 | `419b9385...` |
| UD-Q4_K_XL/...-00001 | Q4 (Q4_K_XL), веса+MTP | 24 719 106 144 | 24,7 | `c70ce391c1a6bb464837e52c5c5648292cb48b7ab38fb01b2238ed0676b97cb8` |
| UD-Q4_K_XL/...-00002 | Q4, engram IQ4_NL | 11 520 258 240 | 11,5 | `419b9385...` |
| UD-Q6_K/...-00001 | Q6 (Q6_K), веса+MTP | 29 186 981 984 | 29,2 | `51a62faf719e54096d462a20aa7cb8061213bc5a875c6ba59697461ad3cf52f4` |
| UD-Q6_K/...-00002 | Q6, engram Q8_0 | 21 760 487 616 | 21,8 | `537fac733dd303202d4d13e517fd27eb0726b4e6452a45ae6540fa5db067ba0e` |
| UD-Q6_K_XL/...-00001 | Q6 (Q6_K_XL), веса+MTP | 30 450 999 392 | 30,5 | `078773c03d4bbedf5461189204de507bb064c3b6e4cfab6b5b3a24a6d53e7b8d` |
| UD-Q6_K_XL/...-00002 | Q6, engram Q8_0 | 21 760 487 616 | 21,8 | `537fac73...` (как выше) |
| UD-Q8_K_XL/...-00001 | Q8 (Q8_K_XL), веса+MTP | 40 530 169 952 | 40,5 | `fd55f4db710a8b485d1cbc9fdf251e3e66291c23b97c7215cd97f327687fa9c7` |
| UD-Q8_K_XL/...-00002 | Q8, engram Q8_0 | 21 760 487 616 | 21,8 | `537fac73...` |
| Q8_0/Qwen4-35B-A3B-Q8_0-00001-of-00002.gguf | Q8 (станд. Q8_0), веса+MTP | 38 232 743 776 | 38,2 | `f39d36937454185d1b29cd90efba3a00ab83ff99e21dccd63df153948a8909f8` |
| Q8_0/...-00002 | Q8, engram Q8_0 | 21 760 487 616 | 21,8 | `537fac73...` |
| UD-IQ1_S/...-00001 | IQ1_S | 9 752 076 384 | 9,8 | `83f6df72874c45d9340bb44a4de493a20484422035cb1c9b25cbf36d807a9a96` |
| UD-IQ1_S/...-00002 | engram IQ4_NL | 11 520 258 240 | 11,5 | `419b9385...` |
| UD-IQ1_M/...-00001 | IQ1_M | 10 825 818 208 | 10,8 | `0e9808d380980e82a8bee74e3c5df7d009b0c2534d9649f277a6cb22d1e3a7bf` |
| UD-IQ1_M/...-00002 | engram IQ4_NL | 11 520 258 240 | 11,5 | `419b9385...` |
| UD-IQ2_XXS/...-00001 | IQ2_XXS | 11 876 524 128 | 11,9 | `514843cfeff9b3d621db01b91ede4607b8796b2a3ad84a22120914bbc1cfa295` |
| UD-IQ2_XXS/...-00002 | engram IQ4_NL | 11 520 258 240 | 11,5 | `419b9385...` |
| UD-IQ2_XS/...-00001 | IQ2_XS | 12 954 108 000 | 13,0 | `cce1a248ac223b741c02c8acb73d50686ce45b9fd2f6ee803a97900217272569` |
| UD-IQ2_XS/...-00002 | engram IQ4_NL | 11 520 258 240 | 11,5 | `419b9385...` |
| UD-IQ2_S/...-00001 | IQ2_S | 14 020 075 616 | 14,0 | `532ceb5d5b32f90d3a75abc52d574440c1eef7bc4b8c32449e26bd33865157fc` |
| UD-IQ2_S/...-00002 | engram IQ4_NL | 11 520 258 240 | 11,5 | `419b9385...` |
| UD-IQ2_M/...-00001 | IQ2_M | 15 092 736 096 | 15,1 | `01099c649b59bf60a5560403b198c0b95267fa631393d108e8ad2580b130be38` |
| UD-IQ2_M/...-00002 | engram IQ4_NL | 11 520 258 240 | 11,5 | `419b9385...` |
| UD-IQ3_XXS/...-00001 | IQ3_XXS | 17 214 963 808 | 17,2 | `5dd9d1b30830d9573649aa1d2d2e5a6533e2f6c8eba27bd6e042c6a2adb50ecb` |
| UD-IQ3_XXS/...-00002 | engram IQ4_NL | 11 520 258 240 | 11,5 | `419b9385...` |
| UD-IQ3_S/...-00001 | IQ3_S | 18 288 935 008 | 18,3 | `63ad2e3c3a7c34cc35d68f94e57a9de3b809831f869510fc2a31663874f21f74` |
| UD-IQ3_S/...-00002 | engram IQ4_NL | 11 520 258 240 | 11,5 | `419b9385...` |
| UD-Q2_K_XL/...-00001 | Q2_K_XL | 16 161 538 144 | 16,2 | `3f2281d1735242bfc7d44d28f151e54a3b3d963c2796b320a2621eca7ef0f75a` |
| UD-Q2_K_XL/...-00002 | engram IQ4_NL | 11 520 258 240 | 11,5 | `419b9385...` |
| UD-Q3_K_XL/...-00001 | Q3_K_XL | 19 360 743 520 | 19,4 | `3ecae346a732f093669d01389afa4f2c3a2cf5cc0642a4fc58e4cc2733050967` |
| UD-Q3_K_XL/...-00002 | engram IQ4_NL | 11 520 258 240 | 11,5 | `419b9385...` |
| UD-Q5_K_S/...-00001 | Q5_K_S | 25 898 205 792 | 25,9 | `391a4f7bd7ed026dd346092b8f7270d653ac6356c347c3179540bc75be68288f` |
| UD-Q5_K_S/...-00002 | engram Q5_1 | 15 360 344 256 | 15,4 | `936673997e4764f046df6db5b59875c26b2b7cd0dfeb4e369458b02bb9c2f25e` |
| UD-Q5_K_M/...-00001 | Q5_K_M | 27 017 822 816 | 27,0 | `413a0f1842e227860408ab126e40f484a9651b46710dc0d08f4383e8c5112d6e` |
| UD-Q5_K_M/...-00002 | engram Q5_1 | 15 360 344 256 | 15,4 | `93667399...` |
| UD-Q5_K_XL/...-00001 | Q5_K_XL | 27 838 636 640 | 27,8 | `763bd7a23d043d632ed6b98554fd29d9dfd9d2e89634c6bb805ddf1a3a4c954a` |
| UD-Q5_K_XL/...-00002 | engram Q5_1 | 15 360 344 256 | 15,4 | `93667399...` |
| BF16/Qwen4-35B-A3B-BF16-00001-of-00003.gguf | BF16, веса+MTP | 36 113 704 416 | 36,1 | `395c2816afa6350a6ad980d892c562912962d59c3057bde68c186536ead23bf1` |
| BF16/...-00002 | BF16, (веса) | 35 736 365 888 | 35,7 | `9a246475f213489e57de82cea4838838f71d82c18dd084ac237107172d21d61f` |
| BF16/...-00003 | BF16, engram-таблица | 40 960 917 696 | 41,0 | `44bd68cdb9d018921156a0f8616163ca89876c37f61152f8ecb88f6496d11dc9` |
| MTP/mtp-Qwen4-35B-A3B-Q8_0.gguf | отдельный MTP (запасной) | 2 006 805 984 | 2,0 | `397b01d27efe1fc0f3f53bafb33f9d4f065cb1c22d7e4b5d042823e03b571f89` |
| engram/Qwen4-35B-A3B-engram-BF16.gguf_file | таблица BF16 | 40 960 917 696 | 41,0 | `a58ad32bc6398722fb79ea3a67f3cce6ac43888cec3842aefd0e10d52016a68f` |
| engram/Qwen4-35B-A3B-engram-Q8_0.gguf_file | таблица Q8_0 | 21 760 487 616 | 21,8 | `0d6fdae2bf06db3dc0275cc307f147b2b4f74d0c1406f22713a6ee45ce4e31ec` |
| engram/Qwen4-35B-A3B-engram-Q5_1.gguf_file | таблица Q5_1 | 15 360 344 256 | 15,4 | `00cb6246372f4365b26eeda2fbda9c73f3a4292477e856be90e61aaf5759d0ae` |
| engram/Qwen4-35B-A3B-engram-IQ4_NL.gguf_file | таблица IQ4_NL | 11 520 258 240 | 11,5 | `da740466adc6ca45106b7bb1612a6f47be3c0079364be382c299aa001287ba2b` |
| mmproj-BF16.gguf | vision-проектор | 902 822 144 | 0,9 | `db3ccef727493272bd338ca87a3e186caaf5fe442118de1c561f7e07ac15a70e` |
| mmproj-F16.gguf | vision-проектор | 899 283 200 | 0,9 | `3805de49141d2695d7d399ec67766b9f9d9b5f7b00050c1f3e78b3793be77ac6` |
| mmproj-F32.gguf | vision-проектор | 1 786 304 768 | 1,8 | `15a5c0d161a770948e7abfc0388d77f9af93bb7b66b9507bbdc7fed592befd4a` |
| imatrix_unsloth.gguf_file | imatrix (калибровка) | 389 173 984 | 0,4 | `47db5944ed3727c94f750061785bdb5949f34e77e8e5ecc715f313d9e5e96694` |

Пояснения:
- Файл 2 (engram) у всех IQ1/IQ2/IQ3/Q2_K_XL/Q3_K_XL/Q4-квантов **одинаков побайтово**
  (SHA `419b9385...`, 11,5 GB); у Q5-квантов — `93667399...`; у Q6/Q8 — `537fac73...`
  (в т.ч. у стандартного `Q8_0/` — тот же файл). Скачивать один общий файл на
  класс достаточно; в репо он продублирован в каждом кванте.
- `BF16-00003` (41,0 GB) и `engram-BF16.gguf_file` — одна таблица, различаются
  только тремя int-ами split-заголовка (unsloth/engram README: *«byte for byte except
  for three split-numbering header integers»*).
- Ответ на вопрос тикета «UD-IQ4_XS / UD-Q4_K_XL — что у unsloth для 16–24 ГиБ
  устройств»: оба кванта есть в репо, но unsloth-рекомендации по железу
  (unsloth docs, Hardware requirements) привязывают 4-бит (21–25 GB) к устройствам
  24 GB (UD-IQ4_XS); 16 GB — это 3-бит UD-Q3_K_XL:
  1-бит → 10–11 GB, 2-бит → 12–16, 3-бит → 17–19, **4-бит → 21–25**, 5-бит → 26–28,
  6-бит → 29–31, 8-бит → 41 GB (RAM+VRAM или unified). По устройствам: 12 GB →
  UD-IQ2_XXS; 16 GB → UD-Q3_K_XL; 24 GB → UD-IQ4_XS; 32 GB/Mac → UD-Q4_K_XL. Для нас
  (2×16 = 32 GB VRAM) Q4-кандидаты: **UD-IQ4_XS (20,5+11,5 = 32,0 GB)** и
  **UD-Q4_K_XL (24,7+11,5 = 36,2 GB)**.
- Репо: license apache-2.0, base_model Qwen/Qwen4-35B-A3B, tags `gguf`, `image-text-to-text`,
  region us.

### 2. NVFP4

**Заявление unsloth** — о приложении, а не о репо: unsloth docs «Run Qwen4 locally»:
*«Unsloth supports MLX, GGUF and NVFP4»* (и в Desktop: *«Search, download, run GGUFs,
MLX, NVFP4 and safetensor models»*). В org `unsloth` NVFP4-репо Qwen4 **нет**
(`unsloth/Qwen4-35B-A3B` — это зеркало official safetensors BF16, см. п. 3). NVFP4-
артефакты Qwen4-35B-A3B лежат у третьих лиц:

**a) local-inference-lab/Qwen4-35B-A3B-NVFP4** (apache-2.0, producer = NVIDIA Model
Optimizer; README: *«Post-training mixed-precision quantized checkpoint … produced
with NVIDIA Model Optimizer … Total checkpoint size is 42.5 GiB (23.4 GiB GPU weights
+ 19.1 GiB FP8 PLE n-gram table)»*, эвал на `vllm/vllm-openai:qwen4`):

| Файл | Размер (байт) | GB | SHA-256 |
|---|---|---|---|
| model-00001-of-00007.safetensors | 10 006 289 304 | 10,0 | `4eca2f7cb816a09282167ae5710d6bd6d955b06f01ac2e00a564ca18ee37bd9b` |
| model-00002-of-00007.safetensors | 10 007 797 968 | 10,0 | `3e5c73b7371c82f9e5b3859855b0562085ce3068480e43cf00fc1f09df4c528f` |
| model-00003-of-00007.safetensors | 5 144 111 432 | 5,1 | `dc9463d9d75ff6de307af9398d111c628ded38d11c893459fd696503f47590cd` |
| model-00004-of-00007.safetensors | 5 120 120 050 | 5,1 | `3417448403b39fd443b4a93396e6beaaac6e7a318f3d9da0617b9e94c189c3fa` |
| model-00005-of-00007.safetensors | 5 120 119 928 | 5,1 | `11b65330b797221ac6c02da9e8d72e701f2a8a7d140a55e2c964f85ddca76221` |
| model-00006-of-00007.safetensors | 5 120 119 928 | 5,1 | `7ab8af02bd0ec789b7e4dadd1b33878ebc878b03f6a537df6a7cebce547c4806` |
| model-00007-of-00007.safetensors | 5 120 119 952 | 5,1 | `1e9b6d3ee544dbcaa4668839e680016fcdc02ca514db8e2e7c756f2d908aadac` |
| **Итого** | **45 638 678 562** | **45,6 (42,5 GiB)** | |

`hf_quant_config.json` (producer modelopt): `quant_algo: MIXED_PRECISION`,
`kv_cache_quant_algo: FP8`, слои: experts → **NVFP4, group_size 16**; линейные
внимания (linear_attn.*) → **MXFP8, group_size 32**; engram/PLE-таблица → **FP8**
(19,1 GiB по README).

**b) RadixArk/Qwen4-35B-A3B-NVFP4** (apache-2.0, modelopt 0.48.0,
`quant_algo: MIXED_PRECISION`; слои NVFP4×40 (experts) + FP8×1; exclude — lm_head,
embed_tokens, hyper_connection, shared_expert и др.):

| Файл | Размер (байт) | GB | SHA-256 |
|---|---|---|---|
| model-00001-of-00011.safetensors | 4 320 101 152 | 4,3 | `566336d97ebfd9aeb83093cf024d40a73240790201dc6c4010e3aa442f189f63` |
| model-00002-of-00011.safetensors | 4 320 101 160 | 4,3 | `8cb0444328c504137fca8ade50c3b4a9f6220cdd94c4a41e25a0bd77d30d5ab5` |
| model-00003-of-00011.safetensors | 4 320 101 160 | 4,3 | `af172e98b6e71431dcaf0ce3c54c418af3b5771703d15d6bb11c19e52de9d35a` |
| model-00004-of-00011.safetensors | 4 320 101 168 | 4,3 | `082608a9178ef1ef898637e4efcdf538db94a22257f704cc9d359254e13950f3` |
| model-00005-of-00011.safetensors | 3 200 074 952 | 3,2 | `8fbb9547980711d6650a4711561d72df9495c657912726d5c567cf24070a970b` |
| model-00006-of-00011.safetensors | 5 001 858 732 | 5,0 | `ffb28872f4e6b7ded5d607543b3efe7a2e4227997cd6688b8d3a22da18c4899f` |
| model-00007-of-00011.safetensors | 5 003 655 704 | 5,0 | `a9c6ee89bdf9226257a667c6dde66d8a9ae981f1ae8282a8c8937439642b5bd3` |
| model-00008-of-00011.safetensors | 4 985 053 736 | 5,0 | `44312db528b88f06f84f33a2b18a5c8635ecbfa9d56fbfb10ab4474d2564239d` |
| model-00009-of-00011.safetensors | 5 003 360 472 | 5,0 | `268bd47f06b70c160ecd70a151e2ed5cc18c30af3c3b3f939b7841445fc8a307` |
| model-00010-of-00011.safetensors | 4 783 456 968 | 4,8 | `6679357c331d9c9939dfef1ae087a025c5160d9f7583a08cf915c56d92a885ba` |
| model-00011-of-00011.safetensors | 1 620 050 576 | 1,6 | `7b9c7021126ca84d276d0be9e93030d1b747985c794ed360cd7630d307172623` |
| **Итого** | **46 877 915 780** | **46,9 (43,6 GiB)** | |

**Формально.** Это **safetensors-NVFP4, не GGUF-NVFP4**: checkpoint-файлы — обычные
`.safetensors` с `hf_quant_config.json` (NVIDIA Model Optimizer, MIXED_PRECISION:
NVFP4 experts + FP8/MXFP8 остальные + FP8-таблица PLE + FP8 KV). NVFP4 = 4-битное
плавающее (E2M1) с FP8-block-scale. Потребители — vLLM/SGLang/TensorRT-LLM (LIL
эвалюировал на vLLM). Для наших движков: llama.cpp NVFP4-safetensors не читает
(только GGUF, где NVFP4-типов нет); для basalt/strata готовые артефакты есть —
см. ниже (01/03 resolved, 02 — в процессе).

**NVFP4-артефакты наших движков** (обновление по resolved 01/03, в процессе 02):
- **basalt**: `jesdga/Qwen4-35B-A3B-Basalt` — единственный файл
  `Qwen4-35B-A3B-NVFP4.basalt`, 46 176 601 478 байт (46,2 GB / 43,0 GiB),
  SHA-256 `40f7b2c0449eef1bc0d4002776a88d307df57a3ed9e11b0bddf198e9a153dee9`
  (URL: `https://huggingface.co/jesdga/Qwen4-35B-A3B-Basalt/resolve/main/Qwen4-35B-A3B-NVFP4.basalt`);
  лицензия apache-2.0. По тикету 01: experts NVFP4, PLE читается с SSD,
  MTP+DFlash, vision; запускается с одного GPU.
- **strata**: `strata-engine/Qwen4-35B-A3B-Strata` (подробный разбор — тикет 02,
  claimed): `Qwen4-35B-A3B-Balanced.strata` 22 636 199 936 (22,6 GB),
  `...-Compact.strata` 11 489 329 152 (11,5), `...-Ultra.strata` 28 078 309 376 (28,1),
  `...-MTP.strata` 375 226 368 (0,4), `...-Vision.strata` 893 190 144 (0,9),
  `...-PLE-Q4.gguf` 11 520 226 288 (11,5), `...-PLE-Q8_0.gguf` 21 760 423 792 (21,8),
  `...-Loop.safetensors` 147 355 424, папка `tokenizer/` (tiktoken.model,
  tokenizer.json, chat_template.jinja) + `SHA256SUMS.txt` в репо (SHA-256 всех
  файлов, сверить при скачивании).

### 3. Official Qwen/Qwen4-35B-A3B

- **Вес**: 33 safetensors-шарда, **итого 113 646 722 552 байт (113,6 GB)** (BF16;
  engram-таблица входит в те же шарды). `unsloth/Qwen4-35B-A3B` — побайтовое зеркало
  тех же 33 шардов (SHAs совпадают; различаются только README/LICENSE).
- **Лицензия**: apache-2.0 (LICENSE — текст Apache License 2.0; tag `license:apache-2.0`).
- **Что ещё в репо** (зафиксировать для следующей карты):
  - `config.json` — `architectures: Qwen4MoeForConditionalGeneration`, `model_type: qwen4_moe`;
  - **новый токенайзер**: `tiktoken.model` (4,83 MB), `tokenization_qwen4.py`,
    `encoding_qwen4.py`, `processing_qwen4.py`, `qwen4_detector.py`,
    `tokenizer_config.json`, `README-tokenizer.md` — Qwen4 Chat Encoding protocol:
    оригинальный BPE-словарь Qwen3.5 через `tiktoken`, требуется
    `trust_remote_code=True` + `pip install tiktoken`;
  - `tokenizer-compat/` — только backward-compat: `chat_template.jinja` (11,9 KB),
    `tokenizer.json` (13,3 MB), `merges.txt`, `vocab.json`, `tokenizer_config.json`;
  - `preprocessor_config.json`, `processor_config.json`, `video_preprocessor_config.json`
    (vision/видео-препроцессинг), `generation_config.json`,
    `model.safetensors.index.json` (150 KB), `configuration.json`.
- Официальный FP8-вариант существует: `Qwen/Qwen4-35B-A3B-FP8` — 33 шарда,
  **итого 60 165 780 266 байт (60,2 GB)** (apache-2.0). Класс FP8 вне наших
  NVFP4/Q4/Q6/Q8, но референс для следующей карты.

### 4. Класс → файлы и влезание (2×16 GB VRAM = 32 GB, 59 GB RAM; engram offload)

Модельный бюджет: файл 1 (веса+MTP) + файл 2 (engram-таблица) + KV-кэш.
Engram offload: в llama.cpp `-ot per_layer_token_embd=CPU` держит таблицу в RAM
(unsloth/engram README); Unsloth Desktop гонит таблицу на SSD (unsloth docs:
*«auto moves the engram to SSD, reducing 30% of VRAM usage»*). В оценку берём
таблицу в RAM (59 GB), KV-кэш — остаток; контекст 1M в таблицу НЕ входит
(отдельная тема следующей карты).

| Класс | Файлы (unsloth-GGUF) | Сумма | Влезание (32 VRAM + 59 RAM) | Двиги-потребители |
|---|---|---|---|---|
| NVFP4 | local-inference-lab (7 шардов) — 45,6 GB; RadixArk (11) — 46,9 GB; **jesdga .basalt — 46,2 GB**; strata-engine (Balanced 22,6 / Compact 11,5 / Ultra 28,1 GB + PLE-Q4/Q8 gguf) | 45,6–46,9 (safetensors) / 46,2 (basalt) | safetensors: влезает (23,4 GB весов → VRAM, 19,1 GB PLE → RAM), но формат не для наших движков; .basalt — 1 файл 43,0 GiB, по тикету 01: PLE с SSD, ~6 GiB экспертов в RAM, один GPU — влезает; strata — детали тикет 02 | safetensors: vLLM-класс (out of scope); .basalt: **basalt** (тикет 01 resolved: main 0.7.0-dev, сборка main); .strata: **strata** (тикет 02, ожидание); GGUF-NVFP4 для llama.cpp — не существует |
| Q4 (IQ4_XS) | UD-IQ4_XS 20,5 + 11,5 | **32,0** | ✅ файл 1 (20,5) целиком в VRAM, запас ~11 GB под KV; engram 11,5 в RAM. Комфорт | **llama.cpp** (тикет 03: 4-бит влезает); strata (PLE-Q4.gguf 11,5 GB — тикет 02) |
| Q4 (Q4_K_XL) | UD-Q4_K_XL 24,7 + 11,5 | **36,2** | ✅ файл 1 (24,7) в VRAM, запас ~7 GB под KV; engram 11,5 в RAM. Основной Q4-кандидат | **llama.cpp** (тикет 03: 4-бит влезает) |
| Q6 (Q6_K_XL) | UD-Q6_K_XL 30,5 + 21,8 | **52,2** | ⚠️ файл 1 (30,5) влезает в 32 GB VRAM с запасом ~1,5 GB — KV-кэш вынужден делить RAM (или урезанный контекст); engram 21,8 в RAM (всего ~33 GB RAM + KV) — влезает | **llama.cpp** (тикет 03: 6-бит влезает с engram на SSD); strata (Balanced 22,6 GB — тикет 02) |
| Q6 (Q6_K) | UD-Q6_K 29,2 + 21,8 | **50,9** | ⚠️ то же, чуть легче (запас 2,8 GB) | **llama.cpp** (тикет 03: 6-бит влезает) |
| Q8 (Q8_K_XL) | UD-Q8_K_XL 40,5 + 21,8 | **62,3** | ⚠️ файл 1 (40,5) > 32 GB VRAM → ~8–10 GB весов в RAM (RAM: ~8,5+21,8 = 30,3 + KV < 59 ✅); или split 16+16 по GPU + RAM | **llama.cpp — потолок** (тикет 03: 8-бит влезает только так); strata (Ultra 28,1 + PLE-Q8_0 21,8 = 49,9 GB — тикет 02) |
| Q8 (станд.) | Q8_0 38,2 + 21,8 | **60,0** | ⚠️ как Q8_K_XL, ~6–10 GB в RAM | **llama.cpp — потолок** (тикет 03) |

Сопоставление с unsloth-таблицей (Hardware requirements, RAM+VRAM total):
4-бит → 21–25 GB, 6-бит → 29–31, 8-бит → 41 GB — наша сумма 32+59=91 GB покрывает
все классы до Q8 включительно. Оговорка: свободные VRAM/RAM ограничены прод-стекком
(резидентный qwen3.8-27b, RAM-гейты 46/36 GB, красная линия ≥512 MiB на GPU1) —
это расчёт тикета 05.

### 5. URL и команды скачивания

Базовые URL (HF resolve, LFS/xet): `https://huggingface.co/<repo>/resolve/main/<path>`.

```bash
# GGUF (unsloth) — примеры по классам, local-dir → /opt/models/<Имя>
hf download unsloth/Qwen4-35B-A3B-GGUF --include "UD-IQ4_XS/*" --local-dir Qwen4-35B-A3B-GGUF
hf download unsloth/Qwen4-35B-A3B-GGUF --include "UD-Q4_K_XL/*" --local-dir Qwen4-35B-A3B-GGUF
hf download unsloth/Qwen4-35B-A3B-GGUF --include "UD-Q6_K_XL/*" --local-dir Qwen4-35B-A3B-GGUF
hf download unsloth/Qwen4-35B-A3B-GGUF --include "UD-Q8_K_XL/*" "Q8_0/*" --local-dir Qwen4-35B-A3B-GGUF
# vision + MTP-запас + imatrix
hf download unsloth/Qwen4-35B-A3B-GGUF --include "mmproj-F16.gguf" "MTP/*" "imatrix_unsloth.gguf_file" --local-dir Qwen4-35B-A3B-GGUF
# engram-таблицы (mix-n-match / --ple)
hf download unsloth/Qwen4-35B-A3B-GGUF --include "engram/*" --local-dir Qwen4-35B-A3B-GGUF

# NVFP4 (safetensors, если понадобится vLLM-класс)
hf download local-inference-lab/Qwen4-35B-A3B-NVFP4 --local-dir Qwen4-35B-A3B-NVFP4
hf download RadixArk/Qwen4-35B-A3B-NVFP4 --local-dir Qwen4-35B-A3B-NVFP4-radixark
# артефакты движков (классы NVFP4/strata)
hf download jesdga/Qwen4-35B-A3B-Basalt --local-dir Qwen4-35B-A3B-Basalt
hf download strata-engine/Qwen4-35B-A3B-Strata --local-dir Qwen4-35B-A3B-Strata
```

Каждый файл: `curl -L --fail -o <name> "https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF/resolve/main/<путь>"`,
SHA-256 — из таблиц выше (проверка: `sha256sum <name> | grep -F <sha>`).
Для xet-репо `resolve` редиректит на CDN (us.aws.cdn.hf.co); `hf download`
проверяет SHA-256 из LFS pointer автоматически.

## Вывод

- unsloth/Qwen4-35B-A3B-GGUF: 50 LFS-файлов, все SHA-256 собраны (pointer-файлы,
  сверены с API). Каждый квант = 2 файла: веса+вшитый MTP + engram-таблица
  (IQ4_NL 11,5 / Q5_1 15,4 / Q8_0 21,8 GB; «both files» = это). Engram-таблица
  дублируется побайтово внутри класса — скачивать один общий файл на класс +
  папку `engram/` для swap/`--ple`. Vision = отдельный `mmproj-{BF16,F16,F32}.gguf`
  (0,9/0,9/1,8 GB).
- NVFP4: safetensors-артефакты только у третьих лиц (local-inference-lab 45,6 GB,
  RadixArk 46,9 GB; NVIDIA Model Optimizer MIXED_PRECISION: NVFP4 experts +
  FP8/MXFP8, PLE-таблица FP8) — формат vLLM-класса, не для наших движков. Для
  наших движков NVFP4-артефакты готовы: basalt — `jesdga/.../Qwen4-35B-A3B-NVFP4.basalt`
  46,2 GB (тикет 01), strata — `strata-engine/Qwen4-35B-A3B-Strata` (Balanced/
  Compact/Ultra + PLE gguf; тикет 02 в процессе).
- Official: 33 шарда, 113,6 GB, apache-2.0; в репо — tiktoken-токенайзер
  (`trust_remote_code`, `tiktoken.model`), `tokenizer-compat/`, README-tokenizer.md,
  vision-конфиги; есть official FP8 (60,2 GB).
- По железу (32 GB VRAM + 59 GB RAM, engram в RAM): Q4 (IQ4_XS 32,0 / Q4_K_XL 36,2 GB)
  влезает с запасом; Q6 (50,9/52,2 GB) — влезает, но файл 1 почти во всю VRAM;
  Q8 (60,0/62,3 GB) — влезает только с ~8–10 GB весов в RAM. Все классы покрываются.

## Источники

1. HF API `unsloth/Qwen4-35B-A3B-GGUF` (siblings + `tree/main?recursive=true`,
   `lfs.oid`/размеры) + LFS pointer-файлы того же репо (SHA-256).
2. `https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF/raw/main/README.md` и
   `.../engram/README.md` (структура квантов, engram, `--ple`, offload).
3. `https://unsloth.ai/docs/models/qwen4` (Hardware requirements, MTP-таблица,
   mmproj, «Unsloth supports MLX, GGUF and NVFP4», engram на SSD).
4. HF API `local-inference-lab/Qwen4-35B-A3B-NVFP4` + `hf_quant_config.json`
   (modelopt, MIXED_PRECISION, NVFP4 group 16) + README (42,5 GiB = 23,4+19,1,
   эвал на vLLM).
5. HF API `RadixArk/Qwen4-35B-A3B-NVFP4` + `hf_quant_config.json` (modelopt 0.48.0).
6. HF API `Qwen/Qwen4-35B-A3B` (33 шарда, 113,6 GB) + `README-tokenizer.md`,
   `LICENSE`, `config.json`; `Qwen/Qwen4-35B-A3B-FP8` (60,2 GB);
   `unsloth/Qwen4-35B-A3B` (зеркало official, SHAs совпадают).
