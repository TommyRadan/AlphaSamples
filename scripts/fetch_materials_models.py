#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2015-2026 Tomislav Radanovic

"""Fetches the materials project's Khronos sample models into
content/models/khronos/ from KhronosGroup/glTF-Sample-Assets at a pinned
commit, checking each file's SHA-256, and resizes the Anisotropy Barn
Lamp's four 2048x2048 textures to 1024x1024 (*_1024.png, Pillow's Lanczos,
saved optimised), pointing its glTF's image URIs at them. Prints the
resized files' SHA-256 beside the ones the materials commit was made with,
which another Pillow version may not reproduce. Run from the AlphaSamples
checkout's root; needs Pillow."""

import hashlib
import pathlib
import sys
import urllib.request

COMMIT = "e124e8d8d7330a5372bc2b4d00d39a4a9d7997ea"
BASE = "https://raw.githubusercontent.com/KhronosGroup/glTF-Sample-Assets/" + COMMIT + "/Models"

# (model, file, sha256) of every file fetched, as the pinned commit has it.
FILES = [
    ("AnisotropyBarnLamp", "AnisotropyBarnLamp.bin", "50f196f7613c3cf40886c0058c8f4a51f6118d5654879f41bb2fcdb5ba989871"),
    ("AnisotropyRotationTest", "AnisoDonutLabels.png", "2dc261bb7e042731d9d329377dfcda549b2c6a1ee4c8421e494701c697aaae77"),
    ("AnisotropyRotationTest", "AnisoDonuts.bin", "f86a69241db285ba73442aac895192dbb878f307b90b30175b2230166d68004b"),
    ("AnisotropyRotationTest", "AnisoRotation10_Linear.png", "3f0b20da89914605cb3b68c62b393837836c26ea389fb837faced1ae00c4270c"),
    ("AnisotropyRotationTest", "AnisoRotation30_Linear.png", "8e18ed0d8339b08c8ef97158d0d4c831ae736758615c42f5610b27089c14cc4f"),
    ("AnisotropyRotationTest", "AnisotropyRotationTest.gltf", "fa88231997dce23a3c6bfe2487b917725f2be9c24b6d358adb37e607d68ba0cc"),
    ("AnisotropyRotationTest", "GridWithMarkers.png", "a8f3c5da29eece1ba340cb00c0e07dafc67e385d02aedd932962f0382488fa25"),
    ("AnisotropyRotationTest", "GridWithMarkers_30deg.png", "367bd299208810b8b885f4346b6849732cf61ed2c7ea2e5ebe30c4b293ae5a74"),
    ("AnisotropyRotationTest", "Heights_1d_Normals_v2.png", "defac4f519579595050a626a526345eecae5ef43ea3cd458f1b9f64974fc6ebb"),
    ("ClearCoatCarPaint", "ClearCoatCarPaint.bin", "bc5009cd4d910631806b45645c4b8dec38d352919bea8a53858175a933a6b620"),
    ("ClearCoatCarPaint", "ClearCoatCarPaint.gltf", "3e7365cba16575216298cefa7cd4e535ab413fa69274ddb3815d28fe4e299bd6"),
    ("ClearCoatCarPaint", "ClearCoatCarPaint_Normal.png", "3f1bf8d127374684c89b0d1963ca57d36a8ea59de96bef752b62daebc6362eeb"),
    ("ClearCoatTest", "ClearCoatLabels.png", "b8b006dd13229d51f25a7162e6fd249cd2255c97f3d0fac7f604c61de9ff45d8"),
    ("ClearCoatTest", "ClearCoatTest.bin", "b08f3e07f8050fd117b4b3bb3fa0bb93fd7a3f8dbe509d48e330daf8b754c840"),
    ("ClearCoatTest", "ClearCoatTest.gltf", "c171d3fcac0a9567e9e46c0312408755737bc6450968c0c5fc320cf08ea2bd01"),
    ("ClearCoatTest", "PartialCoating.png", "c0af343c4d9c1e10498acd5d36ab1ca8ed20fe66628af3a69ec42a645555d405"),
    ("ClearCoatTest", "PartialCoating_Alpha.png", "1f1623143d44a08978ddc9ec00a6fe33fb34fc292fc5c46b5ddb0c056c2c316a"),
    ("ClearCoatTest", "PlasticWrap_normals.jpg", "1bd5ce83066aae7ee8af324ada1492dadad0eba9dac15eb629f2be78684a5ce0"),
    ("ClearCoatTest", "RibsNormal.png", "2d8c08bcd0b260a17ad973c4ee1353c48a317302c153aa3b7bb356a6b3689ca3"),
    ("ClearCoatTest", "RoughnessStripes.png", "4cfe60f6d25acdf6fa6396da652783582cad25eb73372f72af3d5ece5a5ea2a8"),
    ("IORTestGrid", "IORTestGrid.bin", "4c281eb95e22c88c158b4529e26de7b53a4e2e8e89b4009250cacfc394248025"),
    ("IORTestGrid", "IORTestGrid.gltf", "3b02fa47725d55f7ca1f056d259174b522cde8571979b1c01b8631c9e266c8c1"),
    ("IORTestGrid", "checker.png", "5ce6a35b4803157654513640ba75608aabd24475b695390773381e7f0242ec23"),
    ("SheenChair", "SheenChair.bin", "bb80869cbb73e6dbacbbcdee8c430cdaa92a7447cce22abbf818b6c673cee427"),
    ("SheenChair", "SheenChair.gltf", "1dd2807082c8ed132b67f19b0e2897d1dc0a03682069b9fdb489aafdead2fb26"),
    ("SheenChair", "chair_fabric_albedo.png", "f70cffab27db1c53211d3882354adf25752096e17e4f02dced5fc48c4b042b28"),
    ("SheenChair", "chair_fabric_normal.png", "38d8f40054c43370aeb85ae286efcdaf34d15b58af3eb4ef71c579cf9cef34ad"),
    ("SheenChair", "chair_label.png", "23ee1533678d2460e993286ff81d40d3148386e5f512d85e0b4a3cd4b0d013e1"),
    ("SheenChair", "chair_occlusion.png", "0623123fbc212728589129fdacd5db5f36a162099a7ba8388e99a4948192e0be"),
    ("SheenChair", "chair_wood_albedo.png", "b090fa7da19eb6553c70dd7e355a198961740f81d834135b70f51f0589e0f133"),
    ("SheenChair", "chair_woodblack_roughnessmetallic.png", "ae9fdb308858ddec38803b23c57a425b557c8cc106df339adee30c6ea6334bbb"),
    ("SheenChair", "chair_woodbrown_roughnessmetallic.png", "ee96adac2b6da29ee778b9b61fa9e4ff74ad6a72d67d92754abe39d488c3911f"),
    ("SpecularTest", "LeftLabels.png", "491def53d2f2fe82aa2d9babad922475661f54c416abc17bc0dbd52e4565de11"),
    ("SpecularTest", "SpecularTest.bin", "c0f38c6c39c65f0d00213ff3cdd37328e9ce6bfaf12af563ff28d50d30659355"),
    ("SpecularTest", "SpecularTest.gltf", "e9e582c705a2fdfa342c9e2c796bbb459e67c4f19518f754364f72ada8791a18"),
    ("SpecularTest", "WhiteGrid.png", "237e82e386d84ab705a69d3b78d1f7c2854422c8c83bd2b824fc2cbd1a907353"),
    ("SpecularTest", "YellowGrid.png", "b0b2c99b097f4a55ed587a58c32a254cc5ff76c0aa028825af0018c65ccdff85"),
    ("SpecularTest", "specularTextureGrid.png", "3232a9a310f6057359bd03a863ea33576406b26df0f951d614e7fee424cf0ae9"),
    ("AnisotropyBarnLamp", "AnisotropyBarnLamp.gltf", "a9cd85ee50b263cee9a8bd5436cb2af1bb0759d6c20e24c1d698b2ad9743dffc"),
    ("AnisotropyBarnLamp", "AnisotropyBarnLamp_anisotropy.png", "a6984933a23e9b01be337e22944abd332300c3f87a0db7debf2d96dd067cb393"),
    ("AnisotropyBarnLamp", "AnisotropyBarnLamp_basecolor.png", "3827208d4de41289a1f698b0153778b14e713b00dd05ba3c5be55f2e19c5a264"),
    ("AnisotropyBarnLamp", "AnisotropyBarnLamp_normalbump.png", "30749a9c852e8179164678e315657f5da37e60e4915f6000fb9dca8f42fd10c7"),
    ("AnisotropyBarnLamp", "AnisotropyBarnLamp_occlusionroughnessmetal.png", "b70aef816e86ec7c2867e7babbaa94d818d9fd587dd2fcd447fc8af0a8055577"),
]

# The barn lamp's files after the resize, as the materials commit holds them.
LAMP_EXPECTED = {
    "AnisotropyBarnLamp.gltf": "070fd5ad2e6e040b4600f1f99108dc12647d5d47e732d7bdd62417f0a2cea3f5",
    "AnisotropyBarnLamp_anisotropy_1024.png": "97c3ca95a47b7907cf96e5a8477d5fb9df6ad8dd1fd34bdef1ab74df8f2ebd66",
    "AnisotropyBarnLamp_basecolor_1024.png": "57b52862c43a82e83cf71dd0b5dc17278282dbc3efc4d593d1e2fb66917242ab",
    "AnisotropyBarnLamp_normalbump_1024.png": "f6bb2aabc83090f43b8017e32b64d81c5b09a3be26e7adc5d03b1c996f4629aa",
    "AnisotropyBarnLamp_occlusionroughnessmetal_1024.png": "2b9fff386e2615e67578bfcb92e5bc3db09b5af99fa4aa9b04705964a14962e7",
}
LAMP_TEXTURES = [
    "AnisotropyBarnLamp_anisotropy.png",
    "AnisotropyBarnLamp_basecolor.png",
    "AnisotropyBarnLamp_normalbump.png",
    "AnisotropyBarnLamp_occlusionroughnessmetal.png",
]


def sha256(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main():
    from PIL import Image

    root = pathlib.Path("content/models/khronos")
    failed = False
    for model, name, expected in FILES:
        target = root / model / name
        target.parent.mkdir(parents=True, exist_ok=True)
        with urllib.request.urlopen(f"{BASE}/{model}/glTF/{name}") as response:
            target.write_bytes(response.read())
        actual = sha256(target)
        if actual != expected:
            print(f"FAIL {model}/{name}: sha256 {actual}, expected {expected}")
            failed = True
    if failed:
        return 1

    lamp = root / "AnisotropyBarnLamp"
    gltf = lamp / "AnisotropyBarnLamp.gltf"
    text = gltf.read_text()
    for name in LAMP_TEXTURES:
        resized = name[: -len(".png")] + "_1024.png"
        Image.open(lamp / name).resize((1024, 1024), Image.LANCZOS).save(lamp / resized, optimize=True)
        (lamp / name).unlink()
        uri = '"uri": "' + name + '"'
        if text.count(uri) != 1:
            print(f"FAIL {gltf}: expected one {uri}")
            return 1
        text = text.replace(uri, '"uri": "' + resized + '"')
    gltf.write_text(text)

    print("Pillow", Image.__version__ if hasattr(Image, "__version__") else "")
    for name, expected in LAMP_EXPECTED.items():
        actual = sha256(lamp / name)
        print(f"{'same' if actual == expected else 'DIFFERENT'}  {name}  {actual}  (materials commit: {expected})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
