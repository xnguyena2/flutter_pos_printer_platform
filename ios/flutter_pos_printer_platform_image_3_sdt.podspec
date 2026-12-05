#
# To learn more about a Podspec see http://guides.cocoapods.org/syntax/podspec.html.
# Run `pod lib lint flutter_pos_printer_platform_image_3_sdt.podspec` to validate before publishing.
#
Pod::Spec.new do |s|
  s.name             = 'flutter_pos_printer_platform_image_3_sdt'
  s.version          = '1.3.1'
  s.summary          = 'ESC/POS printing over Bluetooth LE, TCP and USB.'
  s.description      = <<-DESC
ESC/POS printing over Bluetooth LE, TCP and USB. The iOS Bluetooth LE transport is plain CoreBluetooth.
                       DESC
  s.homepage         = 'https://github.com/xnguyena2/flutter_pos_printer_platform'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'flutter_pos_printer_platform' => 'https://github.com/xnguyena2/flutter_pos_printer_platform' }
  s.source           = { :path => '.' }
  s.source_files = 'flutter_pos_printer_platform_image_3_sdt/Sources/flutter_pos_printer_platform_image_3_sdt/**/*.swift'
  s.dependency 'Flutter'
  s.platform = :ios, '15.0'
  s.frameworks = ['CoreBluetooth']

  # Flutter.framework does not contain a i386 slice.
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES', 'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386' }
  s.swift_version = '5.0'
end
