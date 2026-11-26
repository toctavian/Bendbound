require 'fileutils'

# CocoaPods omits resource globs outside the pod root. Stage the phone's source
# sprites inside the pod at installation time so both displays use identical art.
artwork = File.expand_path('../../../assets/motorcycles', __dir__)
staged = File.join(__dir__, 'Resources', 'Motorcycles')
FileUtils.mkdir_p(staged)
Dir.glob(File.join(artwork, '*.png')).each do |source|
  destination = File.join(staged, File.basename(source))
  FileUtils.cp(source, destination) unless File.exist?(destination) && FileUtils.compare_file(source, destination)
end
FileUtils.cp(File.expand_path('../../../routing/catalogue/service/uk-boundary.json', __dir__), File.join(__dir__, 'Resources', 'uk-boundary.json'))

Pod::Spec.new do |s|
  s.name = 'BendboundCarPlay'
  s.version = '1.0.0'
  s.summary = 'Bendbound CarPlay navigation'
  s.description = s.summary
  s.license = 'MIT'
  s.author = 'Bendbound'
  s.homepage = 'https://bendboundapp.com'
  s.platforms = { :ios => '16.4' }
  s.swift_version = '5.9'
  s.source = { :git => 'https://github.com/toctavian/Bendbound' }
  s.static_framework = true
  s.dependency 'ExpoModulesCore'
  s.frameworks = 'CarPlay', 'MapKit', 'CoreLocation', 'AVFoundation'
  s.source_files = '**/*.swift'
  s.preserve_paths = 'deduplicate-maplibre-signature.sh'
  s.script_phase = {
    :name => 'Deduplicate shared MapLibre archive signature',
    :script => '/bin/sh "${PODS_TARGET_SRCROOT}/deduplicate-maplibre-signature.sh"',
    :execution_position => :after_compile,
    :always_out_of_date => '1'
  }
  s.resource_bundles = { 'BendboundCarPlayAssets' => ['Resources/Motorcycles/*.png', 'Resources/uk-boundary.json'] }
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES' }
end
