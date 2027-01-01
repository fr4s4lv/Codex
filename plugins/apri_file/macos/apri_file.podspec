Pod::Spec.new do |s|
  s.name             = 'apri_file'
  s.version          = '1.0.0'
  s.summary          = 'File aperti con Codex.'
  s.homepage         = 'https://github.com/fr4s4lv/Codex'
  s.license          = { :type => 'MIT' }
  s.author           = { 'Codex' => 'frasalv@msn.com' }
  s.source           = { :path => '.' }
  s.source_files     = 'Classes/**/*'
  s.dependency 'FlutterMacOS'
  s.platform         = :osx, '10.15'
  s.swift_version    = '5.0'
end
