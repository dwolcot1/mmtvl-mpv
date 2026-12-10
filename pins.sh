# pins.sh: every input of build.sh, pinned by full commit sha or SHA-256. Sourced by build.sh.
# Nothing here is ever fetched by a branch or tag name alone. A git input is fetched by its commit sha,
# and the fetched commit is checked before a single file of it is written out (fetch_git in build.sh).
# A file input is downloaded to a .part file and checked against its SHA-256 before it is used.

# The release this recipe makes (the GitHub release tag of this repository).
RELEASE_TAG="v0.43.0-dev.1"
RELEASE_URL_BASE="https://github.com/dwolcot1/mmtvl-mpv/releases/download/${RELEASE_TAG}"

# ---- Built from source here ------------------------------------------------------------------------
# name|url|commit|what
GIT_BUILT='
mpv|https://github.com/mpv-player/mpv.git|fada47d1580c5a3dce64c19ddeb5393b1757cd24|mpv master 2026-12-04 (client API 2.7, MPV_RENDER_PARAM_RENDERER); modified: MPVKit patches 0001 (MoltenVK context) and 0002 (Swift build), version string, see source-info/changes.diff
FFmpeg|https://github.com/FFmpeg/FFmpeg.git|74e4393595cf2b5857f0da925c4e0dd74ea306e5|FFmpeg n9.1 (tag object 9d106a4c5a139fac2a62c349817017191217a9d8); modified: the videotoolbox.c edit of MPVKit (Metal keys), see source-info/changes.diff
libplacebo|https://code.videolan.org/kasper93/libplacebo.git|172aff8282f33867aeceb49ba7c68945566210b4|libplacebo master bfdb8dec + MR 962 (its head; MR not merged on 2026-12-10); modified: MR 962, see source-info/changes.diff
'
# libplacebo's submodules, as its tree at 172aff82 records them (path|url|commit). Checked against the tree.
LIBPLACEBO_SUBMODULES='
3rdparty/Vulkan-Headers|https://github.com/KhronosGroup/Vulkan-Headers|74d8a6cb930c68ef617b202c3ff3c59d919e086b
3rdparty/fast_float|https://github.com/fastfloat/fast_float.git|97b54ca9e75f5303507699d27c6b4f4efe4641a1
3rdparty/glad|https://github.com/Dav1dde/glad|73db193f853e2ee079bf3ca8a64aa2eaf6459043
3rdparty/jinja|https://github.com/pallets/jinja|15206881c006c79667fe5154fe80c01c65410679
3rdparty/markupsafe|https://github.com/pallets/markupsafe|297fc8e356e6836a62087949245d09a28e9f1b13
demos/3rdparty/nuklear|https://github.com/Immediate-Mode-UI/Nuklear.git|242f35efa067a46c595645eeda7b1771ea1f83b1
'

# ---- Build scripts and host tools (run here, never shipped) ------------------------------------------
GIT_TOOLS='
MPVKit|https://github.com/mpvkit/MPVKit.git|d9194243bdc68b87d8989376ab52aee7da6c8e0b|MPVKit build scripts (LGPL product path)
BuildShared|https://github.com/mpvkit/BuildShared.git|7650d0ed10152776e3c79c778e2ee4f6c03afb26|shared build scripts used by libplacebo-build
libplacebo-build|https://github.com/mpvkit/libplacebo-build.git|2e695206593508ce3429ab0807d1962d39a6fc9b|libplacebo build scripts
SPIRV-Cross|https://github.com/KhronosGroup/SPIRV-Cross.git|2c32b6bf86f3c4a5539aa1f0bacbd59fe61759cf|vulkan-sdk-1.4.309.0, built by libplacebo-build (its libraries are not packaged)
glslang|https://github.com/KhronosGroup/glslang.git|d1af4663be4afac702c852479b233a93272165b9|16.7.0, host tool (FFmpeg compiles its Vulkan shaders with it)
'

# ---- Prebuilt by MPVKit's CI (github.com/mpvkit/<lib>-build releases) ------------------------------------
# The 20 xcframeworks this package ships unchanged in code (thinned to macOS arm64 and strip -S'd here).
# name|url|sha256 (= the checksum in MPVKit's Package.swift at d919424)
PREBUILT_XCF='
Libcrypto|https://github.com/mpvkit/openssl-build/releases/download/3.3.5/Libcrypto.xcframework.zip|593283be2a90f7fd66f6e6ed331b2f099cf403e0926fe3b4ac09a7062b793965
Libssl|https://github.com/mpvkit/openssl-build/releases/download/3.3.5/Libssl.xcframework.zip|ff5ffd43d015d7285fd37e4a3145b25cbd8d2842740bd629a711c299a20e226a
gmp|https://github.com/mpvkit/gnutls-build/releases/download/3.8.11/gmp.xcframework.zip|ad33c7a08f4cdcb9924c8f0e6d9a054dad33d7794b97667bf8b6fb2b236ae585
nettle|https://github.com/mpvkit/gnutls-build/releases/download/3.8.11/nettle.xcframework.zip|0fdf3ebf8bd7b8bc8eee837cf27261cb4c52ae520b6576a2f468656aa1691e02
hogweed|https://github.com/mpvkit/gnutls-build/releases/download/3.8.11/hogweed.xcframework.zip|25727c9fa67287fa0a4f4722f88bb8be669b23cd7e837e2d00870eb8a25d3f27
gnutls|https://github.com/mpvkit/gnutls-build/releases/download/3.8.11/gnutls.xcframework.zip|3dbec5809339189bf9679e218c6cff387ebf8fb72745927835afc2678f5c9f4d
Libunibreak|https://github.com/mpvkit/libass-build/releases/download/0.17.5/Libunibreak.xcframework.zip|940d9833cf4477d0a260d9f2b4066125bc0ff7bbc111ac3c90e774765b77a559
Libfreetype|https://github.com/mpvkit/libass-build/releases/download/0.17.5/Libfreetype.xcframework.zip|496ca62488530e14b1e4624d20ee2b237c0bd675cd70c19da578a5768302d02d
Libfribidi|https://github.com/mpvkit/libass-build/releases/download/0.17.5/Libfribidi.xcframework.zip|bc15e097b892f2f90424e4a27ba287070cc2f98a74a4da10e6d2481d15cf5ff9
Libharfbuzz|https://github.com/mpvkit/libass-build/releases/download/0.17.5/Libharfbuzz.xcframework.zip|aa8e0b9ca0387dac74e3e93c86e34d11982bb013b28022d0e6966a8427a35b2e
Libass|https://github.com/mpvkit/libass-build/releases/download/0.17.5/Libass.xcframework.zip|3f4c576d2818ceb4544aa2a20e1f55846511c5e706fd19adc3ea9fd842270498
Libbluray|https://github.com/mpvkit/libbluray-build/releases/download/1.4.0/Libbluray.xcframework.zip|bc037d34e2b0b5ab7f202fb371f5fb298136cc66fdf406c2172185d06f53f18d
Libuavs3d|https://github.com/mpvkit/libuavs3d-build/releases/download/1.2.1-fix/Libuavs3d.xcframework.zip|bd5256081486d16c51c868d755bf70266c424b54c895269580de44ec6707f789
Libdovi|https://github.com/mpvkit/libdovi-build/releases/download/3.3.2/Libdovi.xcframework.zip|e693e239808350868e79c5448ef9f02e2716bc822dd8632a41a368a1eae5ca7d
MoltenVK|https://github.com/mpvkit/moltenvk-build/releases/download/1.4.2/MoltenVK.xcframework.zip|aee189c54ad7c62bf734a3dc51eb4cfad5685d1d63b0ec519ecd1b437c332418
Libshaderc_combined|https://github.com/mpvkit/libshaderc-build/releases/download/2025.5.0/Libshaderc_combined.xcframework.zip|758047b615708575b580eb960a2d083f760a29dc462d6eaa360416c946ce433b
lcms2|https://github.com/mpvkit/lcms2-build/releases/download/2.17.0/lcms2.xcframework.zip|dc0dce0606f6ab6841a8ec5a6bd4448e2f3ef00661a050460f806c9393dc6982
Libdav1d|https://github.com/mpvkit/libdav1d-build/releases/download/1.5.3/Libdav1d.xcframework.zip|d1a32ae6a1f0193e9f05c44c9176844af7f6d2a58cb33843f6f1b8dfd9224083
Libuchardet|https://github.com/mpvkit/libuchardet-build/releases/download/0.0.8/Libuchardet.xcframework.zip|ea4f548a230a755e059144657cc9e2ff563c1cdeae03974c38f8b6e1a40303fb
Libluajit|https://github.com/mpvkit/libluajit-build/releases/download/2.1.0-fix/Libluajit.xcframework.zip|3a171ef1627fb88260893dc452f989bd93dd8510814771ba3aff7753470d3f3e
'

# Headers and static libraries the build scripts link FFmpeg, mpv and libplacebo against (their
# "*-all.zip" archives). The scripts download these with wget and never check them; here the wget
# stand-in serves only these files, from downloads/, after their SHA-256 matched.
# url|sha256
PREBUILT_ALL='
https://github.com/mpvkit/gnutls-build/releases/download/3.8.11/gmp-all.zip|cef5c3ff12260528a5971d2bd7bb3bc31ae85fac1235c06eff3de96c28c38aa2
https://github.com/mpvkit/gnutls-build/releases/download/3.8.11/gnutls-all.zip|6e125d9d7be4e09e112950703b0563324f5a05e546782e542b353db360f59b59
https://github.com/mpvkit/gnutls-build/releases/download/3.8.11/nettle-all.zip|7c1606e5acdc0be563f5a6bb19cd2fe3e1e93b30154ac22fc2f80bffcf3151c2
https://github.com/mpvkit/openssl-build/releases/download/3.3.5/openssl-all.zip|8bc37424aa98fdeac17fd00fbeea7b784a39f1f800cc7f9e0c948d3b169c6f2f
https://github.com/mpvkit/lcms2-build/releases/download/2.17.0/lcms2-all.zip|8c118b2c04e2440ecf25ffebfa7952ebb09aba83a71378e3b9ed45dae3a6115a
https://github.com/mpvkit/libass-build/releases/download/0.17.5/libass-all.zip|d5e4b6046d0a4198fb97083816348b2229071749de8c429747a9558c325a1d3a
https://github.com/mpvkit/libass-build/releases/download/0.17.5/libfreetype-all.zip|d5fb41dd3d66c6e433b389a398571b51b8d65f3f9e81f10ee61d5434a647749e
https://github.com/mpvkit/libass-build/releases/download/0.17.5/libfribidi-all.zip|7ae8cf8c8b16a8b4ebc004f3368044d9baf8454398d18d9e8bc37964b04a2fe6
https://github.com/mpvkit/libass-build/releases/download/0.17.5/libharfbuzz-all.zip|ff67179fb84a9a0f34b2ba276c4028823fecd90315cf18496be400cdfc768a3e
https://github.com/mpvkit/libass-build/releases/download/0.17.5/libunibreak-all.zip|a7a9c0afa36e2301eec583e5575c30c1609357045d718565d06faf93abc56617
https://github.com/mpvkit/libbluray-build/releases/download/1.4.0/libbluray-all.zip|c0302f43258ba41d9661dea0be4a7c9c1dd59d30d284ecfbf7319157c8e8a8de
https://github.com/mpvkit/libdav1d-build/releases/download/1.5.3/libdav1d-all.zip|5d9ca131372bc9513100dbc43a59582ad1cf7acf6136ad4e6fecd63dc0075d82
https://github.com/mpvkit/libdovi-build/releases/download/3.3.2/libdovi-all.zip|81b85386016a012391c473674ef96e4e494fa76aef2f7b6c102a335e844644f8
https://github.com/mpvkit/libluajit-build/releases/download/2.1.0-fix/libluajit-all.zip|15a2b0d2b013074cefcfacfcb9df4ea7e5624e76decdb7c3b0556c3068a2816b
https://github.com/mpvkit/libshaderc-build/releases/download/2025.5.0/libshaderc-all.zip|1079da73a292e5b2cea6a02fa2208c4935ead79a98043f81708424510e0ab53f
https://github.com/mpvkit/libuavs3d-build/releases/download/1.2.1-fix/libuavs3d-all.zip|8644c7a8182679dbe762b522356606220bb6d2196a5ec65511eda42ef48b3e7a
https://github.com/mpvkit/libuchardet-build/releases/download/0.0.8/libuchardet-all.zip|21407ffd33ce5550f7adf0759c268ac3c8022a90f80b2a9a25e8273fd27814bb
https://github.com/mpvkit/moltenvk-build/releases/download/1.4.2/MoltenVK-all.zip|551bf9ee4e6fe1f9a148a6aef8eff5e5e6e0c0be9dedda2405812023d4a38c60
https://github.com/mpvkit/moltenvk-build/releases/download/1.4.1/MoltenVK-all.zip|9f65e1025f49c55394da475e40fbe1da8dbd10382d730ce81ebc4c5ac40104d1
'

# ---- Sources of the prebuilt LGPL (and MPL) components, published beside the binaries ----------------
# Never built or run here: packed as source tarballs. The commits are the tags MPVKit's <lib>-build
# repos name at the release tags above. Submodules: only those the library build uses (listed).
# name|url|commit|what
GIT_SOURCE_ONLY='
gnutls|https://github.com/gnutls/gnutls.git|b841c70e101311f5711ad9fd5d24d33684c2c76d|GnuTLS 3.8.11 (tag object c74ab024727c46745a1dfb28b6f11853dd4e5a13), LGPL-2.1-or-later
nettle|https://git.lysator.liu.se/nettle/nettle.git|b8c841dc3278dec0812365f02370b41ea9d4ddee|Nettle 3.10 (tag nettle_3.10_release_20240616), LGPL-3.0-or-later or GPL-2.0-or-later
gmp|https://github.com/alisw/GMP.git|2bbd52703e5af82509773264bfbd20ff8464804f|GMP 6.2.1 (tag v6.2.1 of the mirror gnutls-build uses), LGPL-3.0-or-later or GPL-2.0-or-later
libbluray|https://code.videolan.org/videolan/libbluray.git|9f07fbb2077be7a40b062bcf2463a9941c2a3b13|libbluray 1.4.0 (tag object 0852c0eac309d435f4334baf168620fece742359), LGPL-2.1-or-later; modified: MPVKit libbluray-build patches 0001 and 0002, see source-info/changes.diff; includes its submodule libudfread (LGPL-2.1-or-later)
fribidi|https://github.com/fribidi/fribidi.git|68162babff4f39c4e2dc164a5e825af93bda9983|GNU FriBidi 1.0.16 (tag object 9123b467f080c7ea15509bd7cbd457817544a7e1), LGPL-2.1-or-later
uchardet|https://gitlab.freedesktop.org/uchardet/uchardet.git|ae6302a016088ad07177f86d417b20010053632b|uchardet 0.0.8 (tag object 3ac6d310b4592afd5e1f0da578216495d96ce735), MPL-1.1 or GPL-2.0-or-later or LGPL-2.1-or-later
gnutls-build|https://github.com/mpvkit/gnutls-build.git|e766d4e9a38b8360fc8bb61a523e7ab71b1c2303|MPVKit CI scripts that built gmp, nettle, hogweed, gnutls (release 3.8.11)
libbluray-build|https://github.com/mpvkit/libbluray-build.git|a25a5f013ac647a168716e26b0d4e03dae35b070|MPVKit CI scripts and patches that built libbluray (release 1.4.0)
libass-build|https://github.com/mpvkit/libass-build.git|e08eb5bb3be5137e845f781dc9477d1843f23261|MPVKit CI scripts that built fribidi, freetype, harfbuzz, libunibreak, libass (release 0.17.5)
libuchardet-build|https://github.com/mpvkit/libuchardet-build.git|e6e7f8bf87f35b8919cc32b51575843402aeb479|MPVKit CI scripts that built uchardet (release 0.0.8)
'
# gnutls submodules its library build uses (path|url|commit is read from the gnutls tree and checked).
GNUTLS_SUBMODULES='gnulib devel/libtasn1 cligen'

# ---- Licence texts of the permissive components (blob-less fetch of the commit, then the named files) ---
# name|url|commit|files (space-separated)|licence
GIT_LICENCE_ONLY='
openssl|https://github.com/openssl/openssl.git|f10934c46fef092d04788f01fd0a4eafe3ef715f|LICENSE.txt|Apache-2.0 (OpenSSL 3.3.5)
lcms2|https://github.com/mm2/Little-CMS.git|5176347635785e53ee5cee92328f76fda766ecc6|LICENSE|MIT (Little CMS 2.17)
dav1d|https://github.com/videolan/dav1d.git|b546257f770768b2c88258c533da38b91a06f737|COPYING|BSD-2-Clause (dav1d 1.5.3)
uavs3d|https://github.com/uavs3/uavs3d.git|5914c217debb1e9579b287d5d3154a4d2e010f06|COPYING|see file (uavs3d 1.0)
libdovi|https://github.com/quietvoid/dovi_tool.git|4fd2b2235c9f93582dd4a00e65ee34a07800afd7|LICENSE|MIT (libdovi 3.3.2)
MoltenVK|https://github.com/KhronosGroup/MoltenVK.git|db66022459ffb663aa2b50f6b018bc2e124f5edf|LICENSE|Apache-2.0 (MoltenVK 1.4.2)
shaderc|https://github.com/google/shaderc.git|c4b0af6c3664cd8b33ffddf452514e02a173b4d6|LICENSE|Apache-2.0 (shaderc 2025.5; bundles glslang and SPIRV-Tools)
LuaJIT|https://github.com/LuaJIT/LuaJIT.git|b82d612fe6d4d9901e63cb9fb9d7ddd201b03180|COPYRIGHT|MIT (LuaJIT 2.1; branch head on 2026-12-10, the text is the same across 2.1)
libass|https://github.com/libass/libass.git|4a05d8127f525943ebf45fdc6497c9e665947f0d|COPYING|ISC (libass 0.17.5)
harfbuzz|https://github.com/harfbuzz/harfbuzz.git|b0ffab42d473eb380ad0fcf42730e0f1868cbc97|COPYING|MIT-style (HarfBuzz 14.2.0)
freetype|https://github.com/freetype/freetype.git|0a0221a1347e2f1e07c395263540026e9a0aa7c7|LICENSE.TXT docs/FTL.TXT|FTL, chosen over GPL-2.0 (FreeType 2.14.3)
libunibreak|https://github.com/adah1972/libunibreak.git|304585d8e2d63187507368d612c3d5fff1486368|LICENCE|Zlib (libunibreak 6.1)
'

# ---- Upstream release used to check a mirror (data only; never built or run) --------------------------
# GMP's source above comes from a GitHub mirror (the one MPVKit's CI used). build.sh compares that tree
# with the official release tarball from gmplib.org, fetched by the SHA-256 below (the hash of that
# file on 2026-12-10, which ftp.gnu.org's copy also has), and records the result in BUILD-INFO.md.
UPSTREAM_GMP='https://gmplib.org/download/gmp/gmp-6.2.1.tar.xz|fd4829912cddd12f84181c3451cc752be224643e87fac497b69edddadc49b4f2'
