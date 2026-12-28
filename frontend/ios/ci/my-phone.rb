# Sets the Xcode project up for this fork's own iPhone and Apple Watch, signed with a free Apple
# account. What it changes is not for committing: run it in a second folder kept for phone builds
# (git worktree add --detach ../openGym-phone origin/main). To build a newer version there:
#
#   git fetch && git checkout -f --detach origin/main
#   cd frontend && npm ci && npm run build:mobile
#   GEM_HOME="$(brew --prefix cocoapods)/libexec" ruby ios/ci/my-phone.rb
#   open ios/App/App.xcworkspace
#
# It adds the watch app and the widgets, gives everything its own bundle id (beside another openGym
# on the phone, not over it) and takes out what a free account cannot sign: NFC and opengym.ch links.
require 'xcodeproj'

ID = 'pedro.opengym.next'
TEAM = 'V3W2Z82AFD'
APP_DIR = File.expand_path('../App', __dir__)

%w[add-watch-app.rb add-widgets.rb].each { |s| system('ruby', File.join(__dir__, s)) || abort("#{s} failed") }

# The ids in the property lists, the entitlements and the Swift that names the App Group.
Dir.glob(File.join(APP_DIR, '{App,OpenGymWidgets,Watch,WatchWidgets}', '*.{plist,entitlements,swift}')).each do |f|
  text = File.read(f)
  changed = text.gsub('ch.opengym.app', ID)
  changed = changed.gsub(%r{(<key>CFBundleDisplayName</key>\s*<string>)openGym</string>}, '\1openGym Next</string>')
  File.write(f, changed) unless changed == text
end

app = File.join(APP_DIR, 'App', 'App.entitlements')
rights = Xcodeproj::Plist.read_from_path(app)
%w[com.apple.developer.nfc.readersession.formats com.apple.developer.associated-domains].each { |k| rights.delete(k) }
Xcodeproj::Plist.write_to_path(rights, app)

project = Xcodeproj::Project.open(File.join(APP_DIR, 'App.xcodeproj'))
project.targets.flat_map(&:build_configurations).each do |c|
  s = c.build_settings
  s['PRODUCT_BUNDLE_IDENTIFIER'] = s['PRODUCT_BUNDLE_IDENTIFIER'].sub('ch.opengym.app', ID) if s['PRODUCT_BUNDLE_IDENTIFIER']
  s['DEVELOPMENT_TEAM'] = TEAM
  s['CODE_SIGN_STYLE'] = 'Automatic'
end
project.save
puts "ready as #{ID}"
