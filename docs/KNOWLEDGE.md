# ความรู้กลางสำหรับ AI — ClipLift

การตรวจไฟล์ส่งออกบน iOS ต้องตรวจทั้งการมีแทร็กเสียงและความยาวของแทร็กเสียง เพราะแทร็กที่ว่างอาจยังถูกนับว่ามีเสียงได้ ชุดทดสอบเนทีฟบน macOS 27.2 ในสภาพแวดล้อมนี้หยุดระหว่างสร้างไฟล์เสียงทดสอบ จึงใช้ผลตรวจชนิดโค้ดแทนผลรันจริงไม่ได้

## งาน HDR ตามแผน V2 (1 ธ.ค. 2569)

- ทางส่งออกปกติของ iOS อ่านและเขียนภาพแบบ BGRA 8 บิต แล้วเขียน H.264 สี SDR ทาง HDR แบบไม่ปรับภาพ 10 บิตมีโค้ดแล้ว แต่ยังไม่ได้ตรวจไฟล์จริง
- ข้อมูลคลิปเพิ่ม `hdrType`, `bitDepth`, `colorRange`; หากไฟล์ไม่บอกค่า จะปล่อยว่าง ไม่เดาจากชื่อรหัสภาพ
- คลิป Dolby Vision บางแบบใช้รหัส `hvc1` และมีข้อมูล `dvvC`; ต้องตรวจข้อมูลนี้ก่อนจัดคลิปเป็น HLG ธรรมดา
- การตรวจ `AVAssetWriter.canApply` บอกได้เพียงว่าค่าตั้งต้น HEVC Main 10 ถูกยอมรับ ยังไม่ยืนยันว่าเข้ารหัสภาพ 10 บิตจริง
- ตัวเลือก HDR ต้องไม่เปิดจนกว่าจะมีทางภาพ 10 บิต การตรวจไฟล์ผลลัพธ์ และการลองบน iPhone จริง
- งานอ้างอิงและผลทดสอบอยู่ใน `docs/HDR_BENCHMARK.md`

ไฟล์นี้เป็นข้อมูลอ้างอิงกลางสำหรับ AI ทุกตัวที่ช่วยเขียนโค้ดในโปรเจกต์นี้ (Claude Code, Codex, Gemini CLI)
ข้อมูลทุกข้อตรวจสอบจริงในโปรเจกต์นี้เมื่อ 28 พ.ย. 2569 ยกเว้นข้อที่เขียนว่า **"ยังไม่ได้ยืนยัน"**
ถ้าข้อมูลเปลี่ยน ให้แก้ไฟล์นี้ทันที
(ชื่อไฟล์ ชื่อคลาส และชื่อคำสั่ง คงไว้เป็นภาษาอังกฤษเพื่อให้ค้นหาในโค้ดได้)

## 1. เครื่องมือที่ใช้ (ตรวจแล้ว)

| เครื่องมือ | รุ่นและหมายเหตุ |
|---|---|
| Flutter | 3.24.4 ติดตั้งผ่าน fvm (`/Users/golf/fvm/versions/3.24.4`), Dart 3.5.4 |
| Xcode | 27.2 |
| CocoaPods | ใช้ผ่าน rbenv (คำสั่ง `pod`) |
| Android SDK | มีแพลตฟอร์ม 30–35 และ build-tools 35.0.0 |
| Java | Temurin 21 (ตัวหลัก) และ 17 |
| เครื่องมือ build ของ Android | AGP 8.3.1 กับ Gradle 8.7 (AGP 8.1 ใช้กับ Java 21 ไม่ได้ จะขึ้น error `jlink`) |
| มือถือทดสอบ | **iPhone จริง (iPhone 18 Pro ต่อสาย)** ห้ามใช้ Simulator |
| ffmpeg / ffprobe | ไม่ได้ติดตั้ง ให้ตรวจไฟล์ผลลัพธ์ด้วยตัวอ่านข้อมูลวิดีโอของแอปเอง |

ข้อควรรู้: `flutter devices` ของ Flutter 3.24.4 มองไม่เห็น iPhone ที่เป็น iOS 27
ทั้งที่ `xcrun devicectl list devices` เห็นว่าต่ออยู่ ให้รันผ่าน Xcode (`ios/Runner.xcworkspace`)
หรือสคริปต์ `tool/ios_install_release.sh` หรืออัปเกรด Flutter

## 2. ชื่อและตัวตนของแอป

- ชื่อแอป **ClipLift**, ชื่อแพ็กเกจ Dart `cliplift`, รหัสแอปทั้ง iOS และ Android `com.cliplift.app`
- ส่วนเสริมภายในยังใช้ชื่อเดิม `video_enhancer_native` และโฟลเดอร์โปรเจกต์ยังชื่อ `video_enhancer`
- ไอคอนสร้างจาก `tool/icon/make_icon.swift` ได้ไฟล์ `tool/icon/app_icon_1024.png`
  แล้วย่อขนาดด้วย `sips` ลงใน `ios/Runner/Assets.xcassets/AppIcon.appiconset` และ `android/app/src/main/res/mipmap-*`
- ฝั่ง iOS หน้าต่างเลือกวิดีโอปิดก่อนคัดลอกไฟล์ลงพื้นที่งานเสร็จได้ เหตุการณ์ปิดหน้าต่างหลังเลือกไฟล์จึงต้องไม่ถูกนับเป็นการยกเลิก และต้องส่งผลกลับหลังคัดลอกเสร็จเท่านั้น
- ฝั่ง iOS การส่งออกคลิป HDR เป็น SDR ใช้ตัวอ่านของ AVFoundation ขอภาพสี BT.709 ก่อนรับบัฟเฟอร์ 8 บิต แล้วตรวจข้อมูลสี เสียง และชนิดไฟล์ผลลัพธ์ก่อนถือว่าสำเร็จ; ยังต้องตรวจภาพและเสียงบน iPhone จริง
- iOS 27 บังคับให้แอปใช้ระบบหน้าต่างแบบใหม่ (UIScene) แต่แม่แบบของ Flutter 3.24 ยังไม่มี
  จึงสร้าง `SceneDelegate` ไว้ใน `ios/Runner/AppDelegate.swift` ให้เป็นตัวเปิด Flutter ถ้าลบออก แอปจะเด้งออกทันที
- วิธีรันแบบนักพัฒนาและแบบใช้งานจริง ดู `docs/RUNNING.md`

## 3. กฎของตัวแอป

- แผนหลักคือ `docs/CAPCUT_PARITY_PLAN.md` (ขยายจากเอกสารแผนแรกที่ให้ทำแค่ปรับความคมชัด)
- ทำงานในเครื่องทั้งหมด ไม่มีเซิร์ฟเวอร์ ไม่มีการล็อกอิน ไม่เก็บสถิติ และห้ามแก้ไฟล์ต้นฉบับ
- วิดีโอยาวไม่เกิน 3 นาที ส่งออกเป็น MP4 (ภาพ H.264 เสียง AAC) สีแบบ SDR มาตรฐาน Rec.709
  ความละเอียด 720p/1080p/ขนาดเดิม ส่วน 2K/4K แสดงเฉพาะเมื่อตัวเข้ารหัสของเครื่องรองรับ และติดป้ายเบต้า
- ห้ามทำของปลอม: ความคืบหน้าต้องมาจากเวลาของเฟรมที่ประมวลผลจริง หน้าผลลัพธ์ต้องแสดงข้อมูลที่อ่านจากไฟล์จริง
  และบอกว่าบันทึกสำเร็จได้ก็ต่อเมื่อระบบของมือถือยืนยันแล้วเท่านั้น
- หน้าตาคล้าย CapCut ได้ แต่ห้ามใช้ไอคอน รูป หรือโลโก้ของ CapCut ธีมของเราเป็นโทนดำ–ขาว

## 4. โครงสร้างโค้ด

```
lib/
  app/        app.dart (เลือกหน้าที่แสดงตามสถานะของงาน), theme.dart (สีและขนาดต่าง ๆ)
  core/       errors/engine_error.dart, l10n/*.arb (ข้อความไทย/อังกฤษ), utils/format.dart
  features/video_enhance/
    domain/       ข้อมูลวิดีโอ, ค่าที่ผู้ใช้ปรับ + FilterParams, ค่าการส่งออก, เหตุการณ์ระหว่างส่งออก, สถิติภาพ
    application/  SessionController (สถานะหลักของงาน), ExportController, PreviewController, PresetAnalyzer, providers
    data/         VideoEngine (ตัวกลางคุยกับโค้ดเนทีฟ), WorkspaceStore (โฟลเดอร์ชั่วคราว), GalleryRepository
    presentation/ หน้าจอ (home, editor, export_progress, result, settings) และชิ้นส่วนหน้าจอ
packages/video_enhancer_native/   ส่วนเสริมภายใน คุยกับ Flutter ผ่าน MethodChannel และ EventChannel
  ios/Classes/   Plugin.swift (เชื่อม Flutter, หน้าเลือกวิดีโอ, บันทึกลงคลังรูป)
                 FilterPipeline, VideoInspector, FrameAnalyzer, PreviewEngine, ExportEngine (ไม่ใช้ UIKit)
  ios/Harness/   โปรแกรมทดสอบบน Mac ที่คอมไพล์ไฟล์ข้างบนแล้วส่งออกวิดีโอจริง
  android/       Kotlin: ตัวเชื่อม, VideoInspector + FrameAnalyzer, EnhanceShader (โค้ดฟิลเตอร์ GLSL),
                 EnhanceGlEffect (ฟิลเตอร์สำหรับ Media3), PreviewRenderer (ทำภาพตัวอย่าง), ExportEngine
```

สิ่งที่ตัดสินใจไว้แล้ว

- **คำนวณค่าฟิลเตอร์ที่เดียว**: `FilterParams.fromSettings` ฝั่ง Dart แปลงค่าจากแถบเลื่อนเป็นค่าจริงของฟิลเตอร์
  (ความคม 0–0.6, ลดนอยส์ 0–1, ความชัด 0–1, คอนทราสต์ ×0.8–1.2, ความอิ่มสี ×0.7–1.3, ความสว่าง ±0.5 EV)
  แล้วส่งตัวเลขชุดเดียวกันให้ทั้ง iOS และ Android
- **ภาพเทียบก่อน/หลัง ใช้ภาพนิ่ง**: ตอนหยุดเล่น โค้ดเนทีฟทำภาพต้นฉบับและภาพหลังปรับที่วินาทีเดียวกัน
  ด้วยฟิลเตอร์ชุดเดียวกับตอนส่งออก ตอนกดเล่นจะแสดงวิดีโอต้นฉบับ และหน้าจอบอกไว้ชัดเจน
- รัศมีของฟิลเตอร์ปรับตามขนาดภาพ โดยอิงด้านสั้น 1080 จุด ภาพตัวอย่างที่เล็กกว่าจึงดูเหมือนไฟล์ที่ส่งออก
- **วิเคราะห์วิดีโออัตโนมัติ**: โค้ดเนทีฟสุ่มภาพไม่เกิน 8 ภาพ ขนาดไม่เกิน 360 จุด
  คำนวณความสว่างเฉลี่ย, ช่วงสว่าง/มืด, ส่วนที่สว่างหรือมืดจนเสียรายละเอียด, ความคม (Laplacian variance),
  และปริมาณนอยส์ (วิธี Immerkær) แล้วฝั่ง Dart (`PresetAnalyzer`) ใช้ค่ากลางตัดสินว่าใช้สไตล์ไหน
  ถ้าวิเคราะห์ไม่ได้จะใช้สไตล์ "ธรรมชาติ" เกณฑ์ตอนนี้ยังเป็นค่าประมาณ ต้องปรับด้วยคลิปจริง
- **ส่งออกได้ทีละงาน**: โค้ดเนทีฟล็อกไว้ (ส่งซ้อนจะได้ error `EXPORT_BUSY`) และฝั่งหน้าจอก็ปิดปุ่มไว้ด้วย
  ทุกเหตุการณ์มีรหัสงาน (`jobId`) และเลขลำดับ (`sequence`) ฝั่ง Dart ทิ้งเหตุการณ์ที่เก่าหรือไม่ใช่ของงานนี้
  ความคืบหน้าจะไม่ถอยหลัง และถามสถานะล่าสุด (`getJobStatus`) ได้ถ้าพลาดเหตุการณ์ไป
- ไฟล์ส่งออกเขียนลง `<job>.partial.mp4` ก่อน ตรวจขนาดภาพและความยาว (คลาดได้ไม่เกิน 100 มิลลิวินาทีหรือ 1 เฟรม บวก 50)
  แล้วจึงเปลี่ยนชื่อเป็นไฟล์จริง
- โฟลเดอร์ทำงาน: `<โฟลเดอร์ชั่วคราว>/ve_sessions/<id>/{input,preview,output}` ลบทิ้งเมื่อเปิดแอปใหม่หรือเริ่มงานใหม่

## 5. ข้อควรรู้ของแต่ละระบบ

### iOS (AVFoundation + Core Image รองรับ iOS 15 ขึ้นไป)

- ลำดับการทำงาน: อ่านเฟรมด้วย `AVAssetReader` → หมุนภาพตาม `preferredTransform` → `CINoiseReduction` (ลดนอยส์)
  → `CILanczosScaleTransform` (ย่อขยาย ต้อง clamp ขอบก่อน ไม่งั้นขอบจะดำ) → `CISharpenLuminance` (ความคม)
  → `CIUnsharpMask` (ความชัด) → `CIExposureAdjust` (ความสว่าง) → `CIColorControls` (คอนทราสต์, ความอิ่มสี)
  → เขียนลงบัฟเฟอร์ของ `AVAssetWriter` → เข้ารหัส H.264 High และตั้ง `shouldOptimizeForNetworkUse` ให้เปิดดูออนไลน์ได้เร็ว
- เสียง: ถ้าเป็น AAC อยู่แล้วคัดลอกตรง ๆ (`outputSettings: nil` + `sourceFormatHint`)
  ถ้าเป็นแบบอื่นจะถอดเป็น PCM แล้วเข้ารหัสเป็น AAC ใหม่ (ไม่เกิน 2 ช่อง, 44.1 หรือ 48 kHz)
- ลดเฟรมเรต: ทิ้งเฟรมตามเวลาของเฟรม ไม่มีการเพิ่มเฟรมซ้ำ
- HDR: ขอสี Rec.709 ตอนอ่านเฟรม (`AVVideoColorPropertiesKey`) ให้ระบบแปลงเป็น SDR เอง **ยังไม่ได้ยืนยันกับคลิป HDR จริง**
- ต้องป้อนภาพและเสียงให้ `AVAssetWriter` **พร้อมกัน** (`requestMediaDataWhenReady`) ถ้าป้อนทีละอย่างจะค้างตลอดไป
- Xcode 27 ขึ้นเตือนว่า `copyNextSampleBuffer`, `requestMediaDataWhenReady`, `startReading/startWriting` เลิกใช้แล้ว
  แต่ตัวใหม่ใช้ได้เฉพาะ iOS 27 ขึ้นไป ต้องใช้ตัวเดิมต่อไปตราบใดที่ยังรองรับ iOS ต่ำกว่า 27 (คำเตือนนี้ปล่อยได้)
- รหัส error บางตัวของ `AVError.Code` มีเฉพาะบน iOS ให้เทียบด้วยตัวเลข `-11818 / -11819 / -11847`
- ถ้าแอปถูกสลับไปทำงานเบื้องหลังระหว่างส่งออก งานจะหยุดพร้อม error `EXPORT_INTERRUPTED`
  (iOS ไม่ให้ใช้การ์ดจอตอนอยู่เบื้องหลัง)
- หน้าเลือกวิดีโอใช้ `PHPickerViewController` ตั้ง `preferredAssetRepresentationMode = .current` (ไม่แปลงไฟล์)
  และต้องคัดลอกไฟล์ภายในฟังก์ชันที่ระบบเรียกกลับ เพราะไฟล์ชั่วคราวจะถูกลบทันทีที่ฟังก์ชันจบ
- บันทึกลงคลังรูปใช้ `PHPhotoLibrary.requestAuthorization(for: .addOnly)`
  ใน `Info.plist` มีข้อความขออนุญาต `NSPhotoLibraryAddUsageDescription`
  และส่วนเสริมมีไฟล์ประกาศความเป็นส่วนตัว (เหตุผล DiskSpace E174.1 และ FileTimestamp C617.1)

### Android (Media3 1.4.1 + OpenGL ES รองรับ Android 10 ขึ้นไป, compileSdk 34)

- Media3 1.4.1 เป็นรุ่นสุดท้ายที่ build กับ compileSdk 34 ได้ (ค่าตั้งต้นของ Flutter 3.24)
- ลำดับเอฟเฟกต์: `FrameDropEffect.createDefaultFrameDropEffect` (ลดเฟรมเรต)
  → `Presentation` (ย่อขยาย ใช้ `LAYOUT_SCALE_TO_FIT` สำหรับ 9:16 แบบมีขอบ และ `..._WITH_CROP` แบบอื่น)
  → `EnhanceGlEffect` ที่เขียนเอง (`BaseGlShaderProgram` + `GlProgram`)
- โค้ดฟิลเตอร์ `EnhanceShader` ใช้ร่วมกันทั้งตอนส่งออกและตอนทำภาพตัวอย่าง (`PreviewRenderer` วาดภาพนอกจอด้วย EGL)
- ตั้ง `DefaultEncoderFactory.setEnableFallback(false)` เพื่อไม่ให้ระบบลดคุณภาพเองโดยไม่บอก
- HDR ใช้ `Composition.HDR_MODE_TONE_MAP_HDR_TO_SDR_USING_OPEN_GL`
- Media3 อาจเข้ารหัสวิดีโอแนวตั้งเป็นแนวนอนแล้วใส่ค่าการหมุนไว้ ตอนตรวจไฟล์ต้องเทียบขนาดหลังหมุนแล้ว
- หน้าเลือกวิดีโอใช้ `MediaStore.ACTION_PICK_IMAGES` (Android 13 ขึ้นไป) ถ้าไม่มีใช้ `ACTION_GET_CONTENT`
- บันทึกลงคลังรูปผ่าน MediaStore โดยตั้ง `IS_PENDING` ไว้ก่อน ที่โฟลเดอร์ `Movies/ClipLift` ถ้าล้มเหลวให้ลบแถวนั้นทิ้ง
- `flutter build apk --debug` ผ่านแล้ว แต่ **ยังไม่ได้ลองบนมือถือ Android จริง**

## 6. คำสั่งที่ใช้

```sh
flutter pub get
dart format -l 120 lib test packages/video_enhancer_native/lib
flutter analyze
flutter test        # ทดสอบหน่วยย่อย, ตัวควบคุม และหน้าจอ (ใช้ตัวจำลองเฉพาะในการทดสอบเท่านั้น)
packages/video_enhancer_native/ios/Harness/run_harness.sh <โฟลเดอร์ทำงาน>   # ส่งออกวิดีโอจริงด้วยโค้ด iOS บน Mac
flutter build apk --debug
tool/ios_install_release.sh   # build แบบใช้งานจริงแล้วติดตั้งลง iPhone
```

## 7. กฎการทดสอบ

- ตัวจำลองเครื่องมือวิดีโอ (`test/support/fakes.dart`) ใช้ได้เฉพาะในการทดสอบ แอปจริงต้องใช้ `NativeVideoEngine` เสมอ
- การทดสอบหน้าจอครอบคลุมความกว้าง 320 และ 430 จุด ตัวหนังสือใหญ่ 1.3 เท่า ทั้งภาษาไทยและอังกฤษ
- โปรแกรมทดสอบบน Mac สร้างวิดีโอทดสอบเอง ไม่ใช้วิดีโอของคนอื่น
- ก่อนจะบอกว่าเฟสไหนเสร็จบนมือถือ ต้องลองบน iPhone จริงครบ: เลือกวิดีโอ, เล่น, ภาพตัวอย่าง,
  ส่งออก 1080p, ยกเลิก, บันทึกลงคลังรูป และแชร์

## 8. เอกสารอ้างอิงจากผู้พัฒนาแพลตฟอร์ม

- Flutter platform channels: https://docs.flutter.dev/platform-integration/platform-channels
- AVFoundation: https://developer.apple.com/av-foundation/
- Core Image: https://developer.apple.com/documentation/coreimage
- Media3 สำหรับตัดต่อ: https://developer.android.com/media/implement/editing-app
- Android Photo Picker: https://developer.android.com/training/data-storage/shared/photopicker
- FFmpegKit เลิกพัฒนาแล้ว ห้ามใช้: https://github.com/arthenica/ffmpeg-kit
