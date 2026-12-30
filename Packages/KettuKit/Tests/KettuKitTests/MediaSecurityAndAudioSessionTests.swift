import Foundation
import Testing

@testable import KettuKit

@Suite("Media attachment path safety and audio session coordination (#1143, #1184, #1022)")
struct MediaSecurityAndAudioSessionTests {
  private func makeIsolatedWorkspace() throws -> (base: URL, cacheRoot: URL, documents: URL) {
    let base = URL.temporaryDirectory.appending(
      component: "kettu-sec-test-\(UUID().uuidString)", directoryHint: .isDirectory)
    let cacheRoot = base.appending(component: "kettu-media-temp", directoryHint: .isDirectory)
    let documents = base.appending(component: "Documents", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: cacheRoot, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
    return (base, cacheRoot, documents)
  }

  // MARK: - Attachment Name Sanitization (#1143)

  @Test func sanitizesValidAttachmentNamesAndRejectsTraversalPayloads() {
    #expect(MediaFileSafety.sanitizeAttachmentName("Voice note.m4a") == "Voice note.m4a")
    #expect(MediaFileSafety.sanitizeAttachmentName("release-0.4.mp3") == "release-0.4.mp3")
    #expect(MediaFileSafety.sanitizeAttachmentName("  clip_1.wav \n") == "clip_1.wav")
    #expect(MediaFileSafety.sanitizeAttachmentName("中文语音.m4a") == "中文语音.m4a")
    #expect(MediaFileSafety.sanitizeAttachmentName("100% done.m4a") == "100% done.m4a")
    #expect(MediaFileSafety.sanitizeAttachmentName("hello%20world.m4a") == "hello%20world.m4a")

    let rejected: [String?] = [
      nil,
      "",
      "   ",
      ".",
      "..",
      "...",
      "a..b.m4a",
      "../secret.m4a",
      "../../Documents/example.dat",
      "../../Library/Application Support/store.sqlite",
      "..\\..\\Documents\\example.dat",
      "/etc/passwd",
      "nested/clip.m4a",
      "nested\\clip.m4a",
      "clip\0.m4a",
      "clip\n.m4a",
      "clip\r.m4a",
      "clip\u{7F}.m4a",
      "%2e%2e",
      "%2e%2e%2fDocuments%2fexample.dat",
      "foo%2fbar.m4a",
      "foo%5cbar.m4a",
      "foo%00bar.m4a",
      String(repeating: "a", count: MediaFileSafety.maxFileNameBytes + 1),
    ]
    for bad in rejected {
      #expect(MediaFileSafety.sanitizeAttachmentName(bad) == nil, "Expected rejection for \(String(describing: bad))")
      #expect(MediaFileSafety.safeFileName(bad, fallback: "Sound.m4a") == "Sound.m4a")
    }

    // Even an unsafe fallback collapses to the hardcoded safe `"file"`.
    #expect(MediaFileSafety.safeFileName("../../Documents/evil", fallback: "../bad") == "file")
  }

  @Test func contentRefDecodingSanitizesAudioAndVideoAttachmentNames() throws {
    let maliciousAudioJSON = Data(
      #"{"kind":"audio","mimeType":"audio/mp4","data":"AAAA","size":3,"name":"../../Documents/example.dat"}"#.utf8)
    let decodedAudio = try JSONDecoder().decode(ContentRef.self, from: maliciousAudioJSON)
    #expect(decodedAudio == .audio(mimeType: "audio/mp4", data: "AAAA", size: 3, name: nil))

    let maliciousVideoJSON = Data(
      #"{"kind":"video","mimeType":"video/mp4","data":"AAAA","size":3,"name":"%2e%2e%2fDocuments%2fpwn.mp4"}"#.utf8)
    let decodedVideo = try JSONDecoder().decode(ContentRef.self, from: maliciousVideoJSON)
    #expect(decodedVideo == .video(mimeType: "video/mp4", data: "AAAA", size: 3, name: nil))

    let dotAudioJSON = Data(
      #"{"kind":"audio","mimeType":"audio/mpeg","data":"AAAA","size":3,"name":".."}"#.utf8)
    let decodedDot = try JSONDecoder().decode(ContentRef.self, from: dotAudioJSON)
    #expect(decodedDot == .audio(mimeType: "audio/mpeg", data: "AAAA", size: 3, name: nil))

    let safeAudioJSON = Data(
      #"{"kind":"audio","mimeType":"audio/mp4","data":"AAAA","size":3,"name":"Voice note.m4a"}"#.utf8)
    let decodedSafe = try JSONDecoder().decode(ContentRef.self, from: safeAudioJSON)
    #expect(decodedSafe == .audio(mimeType: "audio/mp4", data: "AAAA", size: 3, name: "Voice note.m4a"))
  }

  // MARK: - MediaTempStorage Containment & Non-Recursive Eviction (#1143)

  @Test func mediaTempStorageContainsMaliciousWritesAndNeverDeletesParentDirectories() throws {
    let ws = try makeIsolatedWorkspace()
    defer { try? FileManager.default.removeItem(at: ws.base) }

    // Seed sibling Documents directory with user data that must survive all writes and evictions.
    let sentinel = ws.documents.appending(component: "user-data.txt", directoryHint: .notDirectory)
    try Data("important-user-data".utf8).write(to: sentinel)

    let payloads = [
      "../../Documents/example.dat",
      "../../../Documents/pwn.m4a",
      "../../Documents/..",
      "..",
      ".",
      "sub/clip.m4a",
      "..\\..\\Documents\\evil.m4a",
      "%2e%2e%2fDocuments%2fencoded.m4a",
    ]

    for maliciousName in payloads {
      let staged = try MediaTempStorage.write(
        Data("payload".utf8),
        name: maliciousName,
        fallback: "Sound.m4a",
        in: ws.cacheRoot)
      #expect(staged.file.lastPathComponent == "Sound.m4a")
      #expect(MediaTempStorage.isStrictlyInside(staged.directory, container: ws.cacheRoot))
      #expect(MediaTempStorage.isStrictlyInside(staged.file, container: staged.directory))
      #expect(MediaTempStorage.isStrictlyInside(staged.file, container: ws.cacheRoot))
      #expect(FileManager.default.fileExists(atPath: staged.file.path(percentEncoded: false)))
      #expect(!FileManager.default.fileExists(atPath: ws.documents.appending(component: "example.dat").path))

      // Eviction deletes only the staged file and its empty UUID directory.
      #expect(MediaTempStorage.remove(staged, in: ws.cacheRoot))
      #expect(!FileManager.default.fileExists(atPath: staged.file.path(percentEncoded: false)))
      #expect(!FileManager.default.fileExists(atPath: staged.directory.path(percentEncoded: false)))

      // Sibling Documents directory and user sentinel remain completely intact.
      #expect(FileManager.default.fileExists(atPath: sentinel.path(percentEncoded: false)))
      #expect(try Data(contentsOf: sentinel) == Data("important-user-data".utf8))
    }

    // Streaming creation (`createEmptyFile`) obeys the same strict containment.
    let emptyStaged = try MediaTempStorage.createEmptyFile(
      name: "../../Documents/stream.mp4",
      fallback: "video.mp4",
      in: ws.cacheRoot)
    #expect(emptyStaged.file.lastPathComponent == "video.mp4")
    #expect(MediaTempStorage.isStrictlyInside(emptyStaged.file, container: ws.cacheRoot))
    #expect(MediaTempStorage.remove(emptyStaged, in: ws.cacheRoot))
    #expect(!FileManager.default.fileExists(atPath: emptyStaged.directory.path(percentEncoded: false)))
  }

  @Test func mediaTempStorageRefusesExternalSymlinkAndNonEmptyEvictions() throws {
    let ws = try makeIsolatedWorkspace()
    defer { try? FileManager.default.removeItem(at: ws.base) }

    let sentinel = ws.documents.appending(component: "keep.txt", directoryHint: .notDirectory)
    try Data("keep".utf8).write(to: sentinel)

    // 1. Refuse deleting a file/directory outside `cacheRoot` (e.g., Documents).
    let outsideEntry = StagedTempMediaFile(directory: ws.documents, file: sentinel)
    #expect(!MediaTempStorage.remove(outsideEntry, in: ws.cacheRoot))
    #expect(FileManager.default.fileExists(atPath: sentinel.path(percentEncoded: false)))

    // 2. Refuse deleting `cacheRoot` itself.
    let rootEntry = StagedTempMediaFile(directory: ws.cacheRoot, file: ws.cacheRoot.appending(component: "file"))
    #expect(!MediaTempStorage.remove(rootEntry, in: ws.cacheRoot))
    #expect(FileManager.default.fileExists(atPath: ws.cacheRoot.path(percentEncoded: false)))

    // 3. Refuse sibling prefix-collision directory (`kettu-media-temp-evil/<UUID>`).
    let siblingPrefix = ws.base.appending(component: "kettu-media-temp-evil", directoryHint: .isDirectory)
    let siblingUUID = siblingPrefix.appending(component: UUID().uuidString, directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: siblingUUID, withIntermediateDirectories: true)
    let siblingFile = siblingUUID.appending(component: "secret.txt", directoryHint: .notDirectory)
    try Data("sibling".utf8).write(to: siblingFile)
    #expect(!MediaTempStorage.isStrictlyInside(siblingUUID, container: ws.cacheRoot))
    #expect(!MediaTempStorage.remove(StagedTempMediaFile(directory: siblingUUID, file: siblingFile), in: ws.cacheRoot))
    #expect(FileManager.default.fileExists(atPath: siblingFile.path(percentEncoded: false)))

    // 4. Refuse following a symlinked UUID directory inside `cacheRoot` pointing at `Documents`.
    let symlinkDir = ws.cacheRoot.appending(component: UUID().uuidString, directoryHint: .isDirectory)
    try FileManager.default.createSymbolicLink(at: symlinkDir, withDestinationURL: ws.documents)
    let symlinkedEntry = StagedTempMediaFile(
      directory: symlinkDir,
      file: symlinkDir.appending(component: "keep.txt", directoryHint: .notDirectory))
    #expect(!MediaTempStorage.remove(symlinkedEntry, in: ws.cacheRoot))
    #expect(FileManager.default.fileExists(atPath: sentinel.path(percentEncoded: false)))

    // 5. Refuse following a symlinked file inside a real UUID directory pointing at `Documents/keep.txt`.
    let realUUIDDir = ws.cacheRoot.appending(component: UUID().uuidString, directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: realUUIDDir, withIntermediateDirectories: false)
    let symlinkFile = realUUIDDir.appending(component: "evil.m4a", directoryHint: .notDirectory)
    try FileManager.default.createSymbolicLink(at: symlinkFile, withDestinationURL: sentinel)
    #expect(!MediaTempStorage.remove(StagedTempMediaFile(directory: realUUIDDir, file: symlinkFile), in: ws.cacheRoot))
    #expect(FileManager.default.fileExists(atPath: sentinel.path(percentEncoded: false)))

    // 6. Never recursively delete extra files inside a UUID directory (`rmdir` refuses non-empty dirs).
    let staged = try MediaTempStorage.write(Data("audio".utf8), name: "clip.m4a", in: ws.cacheRoot)
    let extraFile = staged.directory.appending(component: "extra.txt", directoryHint: .notDirectory)
    try Data("do-not-delete".utf8).write(to: extraFile)
    #expect(!MediaTempStorage.remove(staged, in: ws.cacheRoot))
    #expect(!FileManager.default.fileExists(atPath: staged.file.path(percentEncoded: false)))
    #expect(FileManager.default.fileExists(atPath: extraFile.path(percentEncoded: false)))

    // 7. Verified temp file cleanup removes matching `kettu-dl-*` entries and rejects others.
    let dlDir = ws.base.appending(component: "kettu-dl-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: dlDir, withIntermediateDirectories: false)
    let dlFile = dlDir.appending(component: "movie.mp4", directoryHint: .notDirectory)
    try Data("mp4".utf8).write(to: dlFile)
    #expect(!MediaTempStorage.removeVerifiedTempFile(sentinel, expectedDirectoryPrefix: "kettu-dl-", in: ws.base))
    #expect(FileManager.default.fileExists(atPath: sentinel.path(percentEncoded: false)))
    #expect(MediaTempStorage.removeVerifiedTempFile(dlFile, expectedDirectoryPrefix: "kettu-dl-", in: ws.base))
    #expect(!FileManager.default.fileExists(atPath: dlDir.path(percentEncoded: false)))
  }

  // MARK: - AVAudioSession Coordination State Machine (#1184, #1022)

  @Test func voiceClipLifecycleDeactivatesOnPauseStopUnplayableFinishAndHandlesInterruptions() {
    var state = MediaAudioSessionState()
    #expect(!state.sessionActive)
    #expect(!state.hasActivePlayback)

    // Play -> Pause -> Leave session (`stop()`): deactivated immediately on pause, idempotent on stop.
    #expect(state.beginPlayback(for: .voiceClip) == .activatePlayback(mode: .default))
    #expect(state.sessionActive)
    #expect(state.endPlayback(for: .voiceClip) == .deactivate)
    #expect(!state.sessionActive)
    #expect(state.endPlayback(for: .voiceClip) == .none)

    // Resume after pause -> re-activates `.playback` `.default`, then switch to an unplayable clip.
    #expect(state.beginPlayback(for: .voiceClip) == .activatePlayback(mode: .default))
    #expect(state.endPlayback(for: .voiceClip) == .deactivate)
    #expect(!state.sessionActive)

    // Play -> immediate `AVAudioPlayer.play()` failure -> `stop()` still deactivates session.
    #expect(state.beginPlayback(for: .voiceClip) == .activatePlayback(mode: .default))
    #expect(state.endPlayback(for: .voiceClip) == .deactivate)
    #expect(!state.sessionActive)

    // Play -> natural completion -> deactivates session.
    #expect(state.beginPlayback(for: .voiceClip) == .activatePlayback(mode: .default))
    #expect(state.endPlayback(for: .voiceClip) == .deactivate)
    #expect(!state.sessionActive)

    // Play -> system interruption (`.began`): clears active state without forcing `setActive(false)`
    // during the call/Siri interruption; resuming on `.ended(shouldResume: true)` re-activates.
    #expect(state.beginPlayback(for: .voiceClip) == .activatePlayback(mode: .default))
    #expect(state.handleInterruptionBegan() == .none)
    #expect(!state.sessionActive)
    #expect(!state.hasActivePlayback)
    #expect(state.endPlayback(for: .voiceClip) == .none)
    #expect(state.beginPlayback(for: .voiceClip) == .activatePlayback(mode: .default))
    #expect(state.endPlayback(for: .voiceClip) == .deactivate)
  }

  @Test func videoPlaybackActivatesMoviePlaybackAndCoordinatesWithVoiceClipsAndThemeCues() {
    var state = MediaAudioSessionState()
    let videoA = UUID()
    let videoB = UUID()

    // While idle, foreground notification cues may configure `.ambient`.
    #expect(state.actionForAmbientCue() == .configureAmbient)

    // Starting video activates `.playback` (`.moviePlayback`), overriding any prior `.ambient`.
    #expect(state.beginPlayback(for: .video(videoA)) == .activatePlayback(mode: .moviePlayback))
    #expect(state.sessionActive)
    #expect(state.activeMode == .moviePlayback)
    // Repeated state callbacks while already active do not redundantly reconfigure the session.
    #expect(state.beginPlayback(for: .video(videoA)) == .none)

    // Foreground theme notification cues must NOT downgrade an active `.playback` video session.
    #expect(state.actionForAmbientCue() == .none)

    // Pausing or closing the video deactivates the session cleanly, restoring ambient cue eligibility.
    #expect(state.endPlayback(for: .video(videoA)) == .deactivate)
    #expect(!state.sessionActive)
    #expect(state.actionForAmbientCue() == .configureAmbient)

    // Voice clip playing -> video starts playing -> transitions directly to `.moviePlayback`;
    // preempted voice clip ending must NOT deactivate the newly active video session.
    #expect(state.beginPlayback(for: .voiceClip) == .activatePlayback(mode: .default))
    #expect(state.actionForAmbientCue() == .none)
    #expect(state.beginPlayback(for: .video(videoB)) == .activatePlayback(mode: .moviePlayback))
    #expect(state.endPlayback(for: .voiceClip) == .none)
    #expect(state.sessionActive)
    #expect(state.activeMode == .moviePlayback)

    // Stale teardown from an older `VideoModel` (videoA) never disturbs active `videoB`.
    #expect(state.endPlayback(for: .video(videoA)) == .none)
    #expect(state.sessionActive)

    // Stopping `videoB` releases the final playback lease and deactivates the session.
    #expect(state.endPlayback(for: .video(videoB)) == .deactivate)
    #expect(!state.sessionActive)
    #expect(!state.hasActivePlayback)
    #expect(state.actionForAmbientCue() == .configureAmbient)
  }
}
