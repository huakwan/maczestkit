cask "maczestkit" do
  version "1.3.4"
  # Run ./scripts/build-dmg.sh --update-cask before publishing a release to pin the DMG sha256.
  sha256 "e1661f0c21e0d4cd9d28b7768d437e2143f1ce8aa487463f76b10388235de757"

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
