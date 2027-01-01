# Aggiunge al progetto iOS creato da «flutter create» l'estensione di condivisione «PDF con Codex».
require 'fileutils'
require 'xcodeproj'

radice = File.expand_path('../..', __dir__)
ios = File.join(radice, 'ios')
dest = File.join(ios, 'CodexCondividi')
FileUtils.mkdir_p(dest)
FileUtils.cp(File.join(__dir__, 'ShareViewController.swift'), dest)
versione = File.read(File.join(radice, 'pubspec.yaml'))[/^version:\s*([\d.]+)(?:\+(\d+))?/]
nome, numero = $1 || '1.0.0', $2 || '1'
plist = File.read(File.join(__dir__, 'Info.plist')).sub('VERSIONE', nome).sub('NUMERO', numero)
File.write(File.join(dest, 'Info.plist'), plist)

progetto = Xcodeproj::Project.open(File.join(ios, 'Runner.xcodeproj'))
exit 0 if progetto.targets.any? { |t| t.name == 'CodexCondividi' }
app = progetto.targets.find { |t| t.name == 'Runner' }
est = progetto.new_target(:app_extension, 'CodexCondividi', :ios, '13.0')
gruppo = progetto.main_group.new_group('CodexCondividi', 'CodexCondividi')
est.add_file_references([gruppo.new_file('ShareViewController.swift')])
gruppo.new_file('Info.plist')
id_app = app.build_configurations.first.build_settings['PRODUCT_BUNDLE_IDENTIFIER'] || 'it.codex.codex'
est.build_configurations.each do |c|
  b = c.build_settings
  b['INFOPLIST_FILE'] = 'CodexCondividi/Info.plist'
  b['PRODUCT_BUNDLE_IDENTIFIER'] = "#{id_app}.condividi"
  b['PRODUCT_NAME'] = '$(TARGET_NAME)'
  b['SWIFT_VERSION'] = '5.0'
  b['TARGETED_DEVICE_FAMILY'] = '1,2'
  b['IPHONEOS_DEPLOYMENT_TARGET'] = '13.0'
  b['APPLICATION_EXTENSION_API_ONLY'] = 'YES'
  b['GENERATE_INFOPLIST_FILE'] = 'NO'
  b['SKIP_INSTALL'] = 'YES'
  b['CODE_SIGN_STYLE'] = 'Automatic'
  b['LD_RUNPATH_SEARCH_PATHS'] = ['$(inherited)', '@executable_path/Frameworks', '@executable_path/../../Frameworks']
end
# le configurazioni di Flutter (Debug, Profile, Release): l'estensione deve averle tutte
app.build_configurations.map(&:name).each do |n|
  next if est.build_configurations.any? { |c| c.name == n }
  base = est.build_configurations.find { |c| c.name == 'Release' }
  nuova = est.add_build_configuration(n, :release)
  nuova.build_settings.merge!(base.build_settings)
end
app.add_dependency(est)
fase = app.new_copy_files_build_phase('Embed Foundation Extensions')
fase.symbol_dst_subfolder_spec = :plug_ins
fase.add_file_reference(est.product_reference, true).settings = { 'ATTRIBUTES' => ['RemoveHeadersOnCopy'] }
# la fase va prima degli script di Flutter, altrimenti Xcode segnala un ciclo tra le fasi
fasi = app.build_phases
fasi.delete(fase)
indice = fasi.index { |f| f.respond_to?(:name) && f.name.to_s =~ /Thin Binary|Run Script/ } || fasi.length
fasi.insert(indice, fase)
progetto.save
puts 'Estensione CodexCondividi aggiunta'
