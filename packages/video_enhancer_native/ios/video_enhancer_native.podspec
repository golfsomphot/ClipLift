Pod::Spec.new do |s|
  s.name             = 'video_enhancer_native'
  s.version          = '0.1.0'
  s.summary          = 'Native GPU video enhancement engine (AVFoundation + Core Image).'
  s.description      = 'Local plugin for the ClipLift app: inspect, analyze, preview stills and export.'
  s.homepage         = 'https://example.invalid/video_enhancer_native'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'ClipLift' => 'dev@example.invalid' }
  s.source           = { :path => '.' }
  s.source_files     = 'Classes/**/*'
  s.dependency 'Flutter'
  s.platform = :ios, '15.0'
  s.frameworks = 'AVFoundation', 'CoreImage', 'CoreMedia', 'CoreVideo', 'Metal', 'Photos', 'PhotosUI'
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES', 'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386' }
  s.swift_version = '5.0'
  s.resource_bundles = {'video_enhancer_native_privacy' => ['Resources/PrivacyInfo.xcprivacy']}
end
