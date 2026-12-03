# การทดสอบและด่านคุณภาพ

| ระดับ | งาน | การตรวจขั้นต่ำ |
|---|---|---|
| T0 | ข้อความ เอกสาร หรือรูปแบบ UI ไม่เปลี่ยนพฤติกรรม | diff, lint ตามไฟล์, UI checklist หากเกี่ยวข้อง |
| T1 | Dart logic, controller, UI interaction | analyze, unit/widget tests, regression |
| T2 | Native engine, method channel, export, gallery, storage | T1 และ native harness/build ของแพลตฟอร์มที่เกี่ยวข้อง, ตรวจไฟล์จริงและเครื่องจริง |
| T3 | HDR, codec, media integrity, privacy, destructive operations, shared engine | T2 และเปรียบเทียบต้นฉบับ/ผลลัพธ์ด้วยชุดคลิปควบคุม, ตรวจทั้งสองแพลตฟอร์มที่ได้รับผลกระทบ |

## คำสั่ง
- `bash tool/tester.sh all` ตรวจ Flutter analyze และ test รวม
- `bash tool/tester.sh ui` รัน widget tests
- `bash tool/tester.sh logic` รัน domain/application tests
- `bash tool/tester.sh native-ios` รัน Swift harness บน Mac ด้วยพื้นที่ชั่วคราว
- `bash tool/tester.sh impact` ตรวจรูปแบบ diff และรายการไฟล์
- Android: ใช้ Flutter build apk --debug บนเครื่องที่มี SDK และทดสอบเครื่องจริงตาม RUNNING.md
- Swift harness ไม่ใช่การทดสอบบน iPhone จริง; widget tests ไม่ใช่ simulator

## กรณีตรวจตามผลกระทบ
- UI: ขนาดจอเล็ก/ใหญ่, ภาษาไทย/อังกฤษ, loading/empty/error, ปุ่มย้อนกลับ, accessibility, layout overflow
- Export: 1080p/2K/4K ตามที่เครื่องรองรับ, FPS, orientation, duration, เสียง, cancel/retry, พื้นที่ไม่พอ
- Native: codec ไม่รองรับ, permission denied, app background, lifecycle, resource cleanup, method channel error
- HDR: ตรวจ bit depth, codec, color primaries, transfer และ range จากไฟล์ผลลัพธ์จริง ห้ามเดาจากชื่อไฟล์หรือ capability API
- Privacy: ต้นฉบับไม่ถูกแก้, ไม่มีข้อมูลส่วนตัวใน log, temporary files ถูกเก็บกวาด, ไม่ส่งสื่อออกนอกเครื่อง
- Performance: วัดเวลา export, memory, frame drops และ thermal behavior ด้วยคลิป/เครื่องและเงื่อนไขเดียวกัน
- ตรวจผลก่อน release ด้วยไฟล์สังเคราะห์หรือไฟล์ที่ได้รับอนุญาตเท่านั้น

## รายงาน
ระบุระดับความเสี่ยง, คำสั่ง, PASS/FAIL/SKIP, เครื่องและเวอร์ชันที่ใช้, ผลตรวจไฟล์จริง, ข้อจำกัด และงานที่ต้องทำต่อ
ห้ามนับ SKIP เป็น PASS; งานที่ต้องตรวจเครื่องจริงยังไม่พร้อม release หากยังไม่ได้ตรวจ
