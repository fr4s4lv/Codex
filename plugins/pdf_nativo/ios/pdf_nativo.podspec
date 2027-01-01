Pod::Spec.new do |s|
  s.name             = 'pdf_nativo'
  s.version          = '1.0.0'
  s.summary          = 'Disegno delle pagine PDF con PDFKit.'
  s.homepage         = 'https://github.com/fr4s4lv/Codex'
  s.license          = { :type => 'MIT' }
  s.author           = { 'Codex' => 'frasalv@msn.com' }
  s.source           = { :path => '.' }
  s.source_files     = 'Classes/**/*'
  s.dependency 'Flutter'
  s.platform         = :ios, '13.0'
  s.frameworks       = 'PDFKit', 'VisionKit', 'Vision', 'WebKit'
  s.swift_version    = '5.0'
end
