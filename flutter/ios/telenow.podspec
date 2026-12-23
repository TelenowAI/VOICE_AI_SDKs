Pod::Spec.new do |s|
  s.name             = 'telenow'
  s.version          = '0.2.0'
  s.summary          = 'Voice calls with a Telenow agent, and its help on the screen.'
  s.homepage         = 'https://telenow.ai'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'Telenow' => 'https://telenow.ai' }
  s.source           = { :path => '.' }
  s.source_files     = 'telenow/Sources/telenow/**/*.swift'
  s.dependency 'Flutter'
  s.platform         = :ios, '13.0'
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES', 'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386' }
  s.swift_version    = '5.0'
end
