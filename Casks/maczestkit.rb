cask "maczestkit" do
  version "1.3.2"
  # Run ./scripts/build-dmg.sh --update-cask before publishing a release to pin the DMG sha256.
  sha256 "780c1fc01305e3709f23bcf40cab15f5b75bda2d43906dbb2852f271adb68512"

  url "https://github.com/huakwan/maczestkit/releases/download/v#{version}/MacZestKit-#{version}.dmg"
  name "MacZestKit"
  desc "Native macOS utility for cleaning system junk and uninstalling applications"
  homepage "https://github.com/huakwan/maczestkit"

  depends_on macos: :sonoma

  app "MacZestKit.app"

  postflight_steps do
    run "/usr/bin/xattr",
        args:         ["-dr", "com.apple.quarantine", "{{appdir}}/MacZestKit.app"],
        must_succeed: false
  end

  zap trash: [
    "~/Library/Preferences/com.huakwan.maczestkit.plist",
    "~/Library/Saved Application State/com.huakwan.maczestkit.savedState",
  ]

  caveats <<~EOS
    If macOS Gatekeeper blocks the first launch, run:
      xattr -cr /Applications/MacZestKit.app
    or open System Settings -> Privacy & Security -> Open Anyway.
  EOS
end
