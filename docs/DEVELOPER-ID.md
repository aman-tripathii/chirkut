# Waiting for the Apple Developer ID

Things deferred until Chirkut is signed with a paid Apple Developer ID, and other work that must happen before
anyone but the owner installs it. Update this file whenever something new is deferred, and tick items off when they
are done and verified.

Started 2026-12-09. Since 2026-12-17 local builds are signed with the free Apple Development certificate, which has
a team, so the Keychain stops asking for the login password after each rebuild. The self-made "Chirkut Local
Signing" certificate (no team) is the fallback.

## Signing and the hardened runtime

- [ ] **Sign with the Developer ID.** Set `CHIRKUT_SIGN_IDENTITY` to the "Developer ID Application: ... (TEAMID)"
  identity for `scripts/package.sh`. Check: `codesign -dv dist/Chirkut.app` shows the TeamIdentifier.
- [ ] **The library-validation exception goes away by itself.** Local builds add
  `com.apple.security.cs.disable-library-validation` so the app can load its own second-ear libraries
  (`Contents/Frameworks/Ear`). `package.sh` adds it only for ad-hoc and local signing. Check: the entitlement is absent
  (`codesign -d --entitlements - dist/Chirkut.app`) and a conversation still logs "second ear: ready".
- [ ] **The engines get the hardened runtime.** In local builds `llama-server` and the Supertonic helper
  (`chirkut-voice`) run without it, because the hardened runtime refuses libraries from a different team. With a team
  they get `--options runtime`. Check: a local model answers, and the Supertonic voice speaks.
- [ ] **Notarise.** Submit with `notarytool`, staple the app and the DMG, and confirm Gatekeeper accepts it on a Mac
  that never built it (`spctl -a -vv`).
- [ ] **MediaRemote adapter.** Its framework is signed inside out today. Confirm notarisation accepts the Perl-run
  adapter and its framework.

## Permissions and the Keychain

- [ ] **Permission prompts stop repeating.** With no team, macOS treats every new local build as a new app: the
  Keychain password, the microphone, Accessibility and Screen Recording can be asked again. With the Developer ID
  they should be asked once. Check after two consecutive builds.
- [ ] **Voice print into the Keychain.** Local builds keep the user's voice print in
  `~/Library/Application Support/Chirkut/Ear/voice-profile.json` (0600). Developer ID builds use the Keychain
  (`VoiceProfile.usesKeychain`). **Add a one-time move from the file to the Keychain, then delete the file**, or users
  coming from a local build relearn their voice from five calls.
- [ ] **Provider keys** (BYOK) already live in the Keychain; confirm they are read without a prompt after an update.
- [ ] **Turn the voice print's Keychain path back on.** Since 2026-12-11 `VoiceProfile.usesKeychain` is `false` on every
  build (tester builds have a team too and were prompted after updates). With the Developer ID, set it from the team
  again (`VoiceProfile.hasTeam`) together with the file-to-Keychain move above.
- [ ] **Data protection keychain.** Items are in the file-based login keychain, where `kSecAttrAccessible` has no
  effect and a changed signature can ask for the password. `kSecUseDataProtectionKeychain` needs a keychain access
  group, which macOS honours only with a provisioning profile. With the Developer ID and a profile, move
  `KeychainStore` there, with a one-time migration of existing items (the review of 2026-12-11).
- Rule kept since 2026-12-11: **no Keychain read at launch.** Only `contains` (attributes, never a prompt) may run at
  startup; secrets are read when a feature is used, off the main thread.

## Downloads the app must do itself (owner's Mac has them installed by hand)

- [ ] **Qwen3-ASR 0.6B Q4_K_M** (590 MB) for the second recogniser, from huggingface.co/handy-computer/Qwen3-ASR-0.6B-gguf,
  with a pinned sha256 and a Download button with progress, like the voice packs.
- [ ] **CAM++ voice print model** (28 MB), sha256 `53cab20ba8f2eb2f6e2d89ecc18e88ef3222169b61b4419cbc13666744a4574b`,
  same treatment.
- [ ] **IndicConformer 600M** (the Hindi recogniser, 0.9 GB after conversion) cannot be a plain Download yet: the
  weights are MIT but gated on Hugging Face (accept terms, log in). Today `scripts/make-indic-ear.py` converts the
  user's own download into `Ear/indic-conformer-hi`. Before hosting the converted file ourselves, read the gate's
  terms; if they allow it, host it with a pinned sha256 like the others.
- [ ] Settings shows these features only once the download is there (it already hides them when the files are missing).
- [ ] Then put the second ear back into the DMG: since 2026-12-10 `package.sh` leaves `Frameworks/Ear` and
  `EarLicences` out of the shared copy (they did nothing on a friend's Mac). `dist/Chirkut.app` still has them.

## Licences and legal, before selling

- [ ] Ship the licence and notice files of transcribe.cpp (MIT), sherpa-onnx (Apache-2.0) and ONNX Runtime (MIT) in
  the app (transcribe.cpp's are in `Contents/Resources/EarLicences`; sherpa-onnx's are not yet).
- [ ] CAM++ voice model: training data undisclosed, may include VoxCeleb (CC BY-SA). Legal read on whether
  share-alike reaches trained weights.
- [ ] IndicConformer (AI4Bharat, MIT): ship its licence notice with the converted model, and keep the Apache-2.0
  notice for the vendored `Sources/CEar/vendor/sherpa-onnx-c-api.h`.
- [ ] "Bhidu": trademark check (Jackie Shroff, classes 25 and 41, May 2024 order).
- [ ] espeak-ng (GPL-3.0) under the Mithi voices: have the arrangement checked or replace it.
- [ ] Supertonic voices (OpenRAIL-M): pass its use restrictions on to users (Settings does at Download).
- [ ] LFM model licence, Gemini terms (character art was made with it), Open-Meteo commercial plan.
- [ ] A licence file for Chirkut itself.

## Auto-updates (Sparkle, wired but dormant)

Sparkle is embedded and signed (`scripts/package.sh`), the app starts its schedule and shows a
Check for updates button (`Sources/Chirkut/Updater.swift`), but every build so far ships the
Info.plist placeholders `__APPCAST_URL__` and `__SPARKLE_ED_KEY__`, which `ChirkutUpdater.usable`
reads as "not set", so nothing runs. To turn it on for a real release:

- [ ] **Generate the signing key once.** Run `.build/artifacts/sparkle/Sparkle/bin/generate_keys`.
  It stores the private key in the login Keychain (never in the repo) and prints the public key.
  Keep a backup of the private key somewhere safe: losing it means no Mac can ever update again.
- [x] **Host: Cloudflare R2** (set up 2026-12-14). Bucket `chirkut-updates`, public access on.
  Feed URL `https://pub-6789b41960544c7eb85802daba63ca87.r2.dev/appcast.xml` is `CHIRKUT_APPCAST_URL`;
  the DMGs sit beside it. The bucket is empty until the first Developer ID release. The feed is public
  to anyone with the URL; the DMGs can move behind the early-access gate later by pointing
  `CHIRKUT_DOWNLOAD_PREFIX` at a gated path. Upload with wrangler, which needs `--remote` or it writes
  to the local simulator: `wrangler r2 object put chirkut-updates/appcast.xml --file … --remote`. The
  signing key (above) is already generated. R2 free tier (10 GB, 1M Class A, 10M Class B per month)
  covers this at $0.
- [ ] **Build and publish in one step.** `scripts/release.sh` wraps it: set `CHIRKUT_APPCAST_URL`,
  `CHIRKUT_SPARKLE_ED_KEY` (the public key), `CHIRKUT_SIGN_IDENTITY` (a Developer ID, required
  because Sparkle refuses an update whose signature does not match the running app), and optionally
  `CHIRKUT_NOTARY_PROFILE`. It builds the signed DMG, copies it into the releases directory, and runs
  `generate_appcast` there to sign every DMG and write `appcast.xml`. Then upload the DMGs and the
  appcast to the host.
- [ ] Confirm `SUFeedURL` and `SUPublicEDKey` in the built `Contents/Info.plist` hold real values,
  not the `__…__` placeholders, and that About shows the Check for updates button.

## Distribution

- [ ] Early-access website with codes (host the Sparkle appcast and DMGs here; see Auto-updates above).
- [ ] Remove or hide development switches in release builds if wanted: `CHIRKUT_TALK_LOG`, `CHIRKUT_DEV_TALK`,
  `CHIRKUT_OPEN_TAB`, `CHIRKUT_EAR_LIBS`. They are harmless (environment only) but should be listed for review.
