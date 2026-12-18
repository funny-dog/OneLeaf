cask "oneleaf" do
  version "1.0.0"
  sha256 "0000000000000000000000000000000000000000000000000000000000000000"

  url "https://github.com/funny-dog/OneLeaf/releases/download/v#{version}/OneLeaf-v#{version}.zip"
  name "OneLeaf"
  desc "Lightweight local-first temporary inbox for notes, sketches, images, and files"
  homepage "https://github.com/funny-dog/OneLeaf"

  auto_updates true
  depends_on arch: :arm64
  depends_on macos: :ventura

  app "OneLeaf.app"

  # 自签名未公证，只删隔离属性，免去首次打开时手动放行
  postflight_steps do
    run "/usr/bin/xattr", args: ["-dr", "com.apple.quarantine", "{{appdir}}/OneLeaf.app"]
  end

  zap trash: [
    "~/Library/Application Support/OneLeaf",
    "~/Library/Preferences/io.oneleaf.app.plist",
  ]

  caveats <<~EOS
    OneLeaf is self-signed and is not notarized by Apple.
    This cask removes the com.apple.quarantine attribute from
    OneLeaf.app after installation, so macOS does not run the
    Gatekeeper first-launch check for this app.

    Quit OneLeaf before upgrading or reinstalling it with Homebrew.
    Because this cask declares auto_updates true, use
      brew upgrade --cask --greedy funny-dog/tap/oneleaf
    if you prefer updating through Homebrew instead of the built-in updater.
  EOS
end
