# models/look.onnx

По этой модели приложение понимает, один ли и тот же **нарисованный** персонаж
на двух картинках. В APK её нет: она скачивается один раз по кнопке в разделе
«Кто на фото».

- Откуда: `ccip-v2-caformer_s36-10/model_feat.onnx` из
  [deepghs/ccip_onnx](https://huggingface.co/deepghs/ccip_onnx), ревизия
  `eb2acdd29af1703388d3d0c04221add322bc9110`.
- Лицензия: OpenRAIL (как у исходной модели). Её ограничения на использование
  действуют и для этого файла.
- Что изменено: веса матричных умножений переведены в 8 бит (onnxruntime
  `quantize_dynamic`, операции MatMul и Gemm, по каналам), поэтому файл занимает
  45 МБ вместо 150.
- SHA-256: `eb4c4d965899e810dc7886854389bbb175c0fef9fc37565c3b5dbfceb70b101f`

Ещё две модели приложение берёт прямо у их авторов: `deepghs/anime_real_cls`
(OpenRAIL) отличает рисунок от фотографии, `deepghs/anime_head_detection` (MIT)
находит головы. Фотографии людей по лицу не сравниваются.

# models/look_fine.onnx

То же самое, «точная» на выбор: реже ошибается, когда лицо закрыто или
картинка мелкая, но втрое медленнее и вдвое тяжелее.

- Откуда: `ccip-caformer_b36-24/model_feat.onnx` из того же
  [deepghs/ccip_onnx](https://huggingface.co/deepghs/ccip_onnx), лицензия та же
  (OpenRAIL).
- Что изменено: матричные умножения в 8 битах, остальные веса в 16, поэтому
  файл занимает 98 МБ вместо 366.
- SHA-256: `b64cdae9a531a0abe019b8f4f988cfa04d66e807af150cfd5cd5762efc65f9fc`

# models/cut, models/tessdata

Вырезание фигур (MobileSAM, Apache 2.0, см. `cut/NOTICE.txt`) и чтение текста
(Tesseract, Apache 2.0). Раньше лежали внутри APK, теперь скачиваются по кнопке
(`lib/services/extra_part.dart`).

# models/ocr

Чтение текста на страницах комиксов (русский, английский, японский, китайский,
в том числе столбцами). Скачивается по кнопке.

- Откуда: [PaddleOCR](https://github.com/PaddlePaddle/PaddleOCR) в формате ONNX
  из [RapidOCR](https://github.com/RapidAI/RapidOCR) 3.10: `PP-OCRv6_det_small`
  (`find.onnx`, без изменений), `PP-OCRv6_rec_small` (`read.onnx`),
  `cyrillic_PP-OCRv5_rec_mobile` (`read_ru.onnx`).
- Лицензия: Apache 2.0.
- Что изменено: у двух читающих моделей на выходе сразу самый вероятный знак и
  уверенность в нём, а список знаков лежит рядом в `.txt`.

# models/age

По этим моделям приложение само ставит метку «обычное», «16+» или «18+».
Скачиваются по кнопке, работают без интернета.

- `signs.onnx` — [SmilingWolf/wd-vit-tagger-v3](https://huggingface.co/SmilingWolf/wd-vit-tagger-v3),
  ревизия `7f6b584d0bd3f55c4531f14ba3d4761b2bccdc0f`, Apache 2.0: что видно на
  картинке.
- `rating.onnx` — `caformer_s36_plus` из
  [deepghs/anime_rating](https://huggingface.co/deepghs/anime_rating), ревизия
  `46be80bfe01a415efa5aa7c025528cac82a8b88a`, MIT: оценка рисунка целиком.
- Что изменено: матричные умножения переведены в 8 бит (onnxruntime
  `quantize_dynamic`).

Ещё три модели приложение берёт прямо у авторов: `deepghs/anime_real_cls`
отличает рисунок от фотографии, `OwenElliott/image-safety-classifier-s` (MIT) и
`deepghs/nudenet_onnx` (Apache 2.0) смотрят на фотографии.
