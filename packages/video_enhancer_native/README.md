# video_enhancer_native

ส่วนเสริมภายในของแอป ClipLift ทำหน้าที่งานวิดีโอทั้งหมดด้วยโค้ดเนทีฟ
(iOS ใช้ AVFoundation กับ Core Image ส่วน Android ใช้ Media3 กับ OpenGL ES)

ฝั่ง Flutter ส่งแค่ตำแหน่งไฟล์และค่าที่ผู้ใช้ปรับ ส่วนการถอดรหัสวิดีโอ ใส่ฟิลเตอร์ด้วยการ์ดจอ
และเข้ารหัสไฟล์ใหม่ ทำในโค้ดเนทีฟทั้งหมด ภาพทีละเฟรมจะไม่ถูกส่งข้ามมาฝั่ง Flutter

## ช่องทางสื่อสารกับ Flutter

- `video_enhancer_native/methods` ใช้เรียกคำสั่ง (ดูรายการใน `lib/video_enhancer_native.dart`)
- `video_enhancer_native/events` ส่งความคืบหน้าการส่งออกกลับมา

## ไฟล์สำคัญ

- iOS (`ios/Classes/`)
  - `Plugin.swift` เชื่อมกับ Flutter, หน้าเลือกวิดีโอ, บันทึกลงคลังรูป
  - `VideoInspector`, `FrameAnalyzer`, `FilterPipeline`, `PreviewEngine`, `ExportEngine` ตัวประมวลผลวิดีโอ
  - `ios/Harness/` โปรแกรมทดสอบบน Mac ที่ส่งออกวิดีโอจริงด้วยโค้ดชุดเดียวกัน
- Android (`android/src/main/kotlin/...`)
  - ใช้ Media3 ส่งออกวิดีโอ และใช้ฟิลเตอร์ OpenGL ชุดเดียวกับภาพตัวอย่าง
