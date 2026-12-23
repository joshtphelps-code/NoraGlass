# Source and licenses

This Native app combines original NoraGlass application code with ReGlassKit. The combined application is distributed under GNU AGPL version 3; see LICENSE. Corresponding application and vendored library source accompanies each unsigned IPA in its source archive.

ReGlassKit is from [cro13/reglass](https://github.com/cro13/reglass), via the existing NoraGlass fork at commit c468305bc57e419b2616e1056f1e19ead03db1f7. The 105 vendored tracked library files are unmodified. Their source hashes are recorded in Vendor/source-pin.json. Existing copyright notices and the package design documentation are preserved.

ReGlassKit depends on [alta/swift-opus](https://github.com/alta/swift-opus), exact version 0.0.2. The library's included Opus notice is preserved at Vendor/ReGlassKit/Sources/ReGlassKit/Resources/opus-LICENSE.txt. Its license remains applicable to Opus.

XcodeGen is used only by the build workflow under its own license, with a pinned release checksum. It is not part of the iPhone application.
