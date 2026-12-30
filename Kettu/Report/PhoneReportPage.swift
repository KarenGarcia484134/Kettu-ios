import ImageIO
import KettuKit
import OSLog
import PhotosUI
import SwiftUI

/// Reporting a problem from this iPhone: what happened (auto-drafted or redrafted by an online
/// computer's agent), up to 4 screenshots, this iPhone's logs/crash/performance reports, selected
/// computers' logs with configurable time range (`1 hour` / `Today` / `2 days`), and a pre-send
/// review step that supports both sending to Kettu and exporting/sharing locally.
struct PhoneReportPage: View {
  struct ScreenshotItem: Identifiable {
    let id = UUID()
    let data: Data
    let kind: String
    let thumb: UIImage?
  }

  private static let maxScreenshots = 4

  /// Opened from the notice after a crash, so its report is ticked.
  var crash = false
  @Environment(AppModel.self) private var app
  @State private var text = ""
  /// The draft a computer wrote, and who wrote it on which computer, while it stands unedited.
  @State private var draft: (text: String, agent: String?, host: String)?
  @State private var redrafting = false
  /// The computers asked for a draft, each once.
  @State private var asked: Set<String> = []
  @State private var withLog = true
  @State private var withCrash: Bool
  @State private var withMetrics = true
  @State private var computers: Set<String> = []
  @State private var computerRange: ReportRange = .today
  @State private var pickedItems: [PhotosPickerItem] = []
  @State private var screenshots: [ScreenshotItem] = []
  @State private var packing = false
  /// What goes once packed, for the user to look over.
  @State private var bundle: PhoneBundle?
  @State private var packed: [(host: HostModel, report: DeviceReport)] = []
  @State private var submission = PhoneReportSubmissionTracker()
  @State private var sentComputers: [PhoneReportSubmissionTracker.SubmittedComputer] = []
  @State private var previewing: ReportFilePreviewItem?
  @State private var sending = false
  @State private var sent: String?
  @State private var failure: String?
  @State private var shared: URL?

  init(crash: Bool = false) {
    self.crash = crash
    _withCrash = State(initialValue: crash || CrashReports.shared.notice)
  }

  private var description: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
  private var crashes: [URL] { CrashReports.shared.files }
  @State private var metrics = MetricReports.shared.files
  private var online: [HostModel] { app.hosts.filter(\.state.isConnected) }
  private var device: String { UIDevice.current.model }
  private var hasSelectedComputers: Bool { online.contains { computers.contains($0.id) } }
  private var canSendToCloud: Bool { app.account.isSignedIn && !app.localMode }

  var body: some View {
    Form {
      if let sent {
        done(sent)
      } else if let bundle {
        review(bundle)
      } else {
        form
      }
    }
    .formPage(Text("Report a problem"))
    // The look-over replaces the form on this same page, so the system's back button and swipe would
    // leave the page and drop what was written. Back goes to the form instead.
    .navigationBarBackButtonHidden(bundle != nil)
    .toolbar {
      if let bundle {
        ToolbarItem(placement: .topBarLeading) {
          Button("Back", image: .chevronLeft) { backToForm(bundle) }
            .labelStyle(.iconOnly)
            .disabled(sending)
        }
      }
      if sent == nil && bundle == nil {
        ToolbarItem(placement: .confirmationAction) {
          if packing {
            ProgressView()
          } else {
            Button("Review", action: pack).disabled(description.isEmpty)
          }
        }
      }
    }
    .sheet(item: $previewing) { item in
      ReportFilePreviewSheet(item: item)
    }
    .failureAlert($failure, title: "Couldn't report the problem")
    .onAppear { if crash { CrashReports.shared.closeNotice() } }
    .task(id: online.map(\.id)) {
      let connectedHosts = online
      await withTaskGroup(of: Void.self) { group in
        for host in connectedHosts {
          group.addTask { await host.refreshCloudEnabled() }
        }
      }
      await drafting(force: false)
    }
    .task(id: "\(withCrash):\(canSendToCloud)") {
      // Signed out or in local mode, the crash report can still be shared by hand.
      guard withCrash, !canSendToCloud, !crashes.isEmpty else {
        if let shared {
          try? FileManager.default.removeItem(at: shared)
          self.shared = nil
        }
        return
      }
      let previous = shared
      let facts = deviceFacts
      let crashFiles = crashes
      let created = await Task.detached(priority: .userInitiated) {
        try? PhoneBundle.make(
          device: facts, log: false, crashes: crashFiles, screenshots: [], keepFiles: false
        ).zip
      }.value
      guard !Task.isCancelled else {
        if let created { try? FileManager.default.removeItem(at: created) }
        return
      }
      if let previous, previous != created {
        try? FileManager.default.removeItem(at: previous)
      }
      shared = created
    }
    .onChange(of: pickedItems) { _, items in
      guard !items.isEmpty else { return }
      Task { await loadScreenshots(items) }
    }
    .onDisappear {
      if let shared { try? FileManager.default.removeItem(at: shared) }
      bundle?.discard()
    }
  }

  // MARK: What happened

  @ViewBuilder private var form: some View {
    Section {
      TextField("What happened, and what you expected", text: $text, axis: .vertical)
        .font(Typography.scaled(16, relativeTo: .callout))
        .lineSpacing(5)
        .lineLimit(4...12)
        .formRowInsets(EdgeInsets(top: 12, leading: 14, bottom: 14, trailing: 14))
    } header: {
      HStack {
        Text("What happened")
        Spacer(minLength: 8)
        if !online.isEmpty {
          Button {
            Task { await drafting(force: true) }
          } label: {
            HStack(spacing: 4) {
              if redrafting {
                ProgressView().controlSize(.mini)
              } else {
                Image(icon: .sparkles).font(Typography.icon(13))
              }
              Text("Draft again")
            }
            .font(Typography.facts)
            .foregroundStyle(Palette.primaryInk)
          }
          .buttonStyle(.plain)
          .disabled(redrafting)
        }
      }
    } footer: {
      if let draft, draft.text == text {
        FormFootnoteMark {
          HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(icon: .sparkles).font(Typography.icon(13))
            if let agent = draft.agent {
              Text("Drafted by \(agent) on \(draft.host) from what it saw lately. Edit it freely.")
            } else {
              Text("Drafted on \(draft.host) from what it saw lately. Edit it freely.")
            }
          }
        }
      }
    }

    Section {
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 10) {
          ForEach(screenshots) { item in
            ZStack(alignment: .topTrailing) {
              Group {
                if let img = item.thumb {
                  Image(uiImage: img).resizable().scaledToFill()
                } else {
                  Palette.subtle.overlay(Image(icon: .image).foregroundStyle(Palette.ink3))
                }
              }
              .frame(width: 82, height: 82)
              .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
              .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                  .strokeBorder(Palette.line, lineWidth: 0.5)
              )

              Button {
                withAnimation(.snappy) {
                  screenshots.removeAll { $0.id == item.id }
                }
              } label: {
                Image(icon: .close)
                  .font(Typography.icon(11, .bold))
                  .foregroundStyle(.white)
                  .frame(width: 22, height: 22)
                  .background(Color.black.opacity(0.65), in: Circle())
              }
              .buttonStyle(.plain)
              .padding(4)
              .accessibilityLabel("Remove screenshot")
            }
          }

          if screenshots.count < Self.maxScreenshots {
            PhotosPicker(
              selection: $pickedItems,
              maxSelectionCount: Self.maxScreenshots - screenshots.count,
              matching: .images
            ) {
              VStack(spacing: 4) {
                Image(icon: .plus).font(Typography.icon(20, .medium)).foregroundStyle(Palette.primaryInk)
                Text("Add")
                  .font(Typography.scaled(12, .medium, relativeTo: .caption))
                  .foregroundStyle(Palette.ink2)
              }
              .frame(width: 82, height: 82)
              .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
              .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                  .strokeBorder(Palette.lineStrong, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
              )
            }
            .buttonStyle(.plain)
          }
        }
        .padding(.vertical, 6)
      }
    } header: {
      HStack {
        Text("Screenshots")
        Spacer()
        Text(
          LocalizedStringResource(
            "Report screenshots count",
            defaultValue: "\(screenshots.count) of \(Self.maxScreenshots)"
          )
        )
        .fontWeight(.regular)
        .monospacedDigit()
      }
    }

    Section {
      Toggle(isOn: $withLog) {
        TwoLineLabel(
          title: Text("This \(device)'s log"), note: Text("Connections, requests and errors"),
          icon: UIDevice.current.userInterfaceIdiom == .pad ? .tablet : .phone)
      }
      if !crashes.isEmpty {
        Toggle(isOn: $withCrash) {
          TwoLineLabel(
            title: Text("This \(device)'s crash report"), note: Text("Where Kettu stopped, from iOS"), icon: .alert)
        }
      }
      if !metrics.isEmpty {
        Toggle(isOn: $withMetrics) {
          TwoLineLabel(
            title: Text("This \(device)'s performance reports"),
            note: Text("Launch times, hangs and memory exits, from iOS"), icon: .speed)
        }
      }
      ForEach(online) { host in
        Toggle(
          isOn: Binding(
            get: { computers.contains(host.id) },
            set: { on in if on { computers.insert(host.id) } else { computers.remove(host.id) } })
        ) {
          Label {
            VStack(alignment: .leading, spacing: 1) {
              Text("\(host.displayName)'s log")
              if host.cloudEnabled {
                Text("\(host.displayName) packs it itself").font(Typography.facts).foregroundStyle(Palette.ink3)
              } else {
                Text("Kettu cloud is off · export & share only").font(Typography.facts).foregroundStyle(Palette.ink3)
              }
            }
          } icon: {
            HostIcon(host.info, size: 19, relativeTo: .callout)
          }
        }
      }
      if hasSelectedComputers {
        VStack(alignment: .leading, spacing: 8) {
          Text("Computer log time range")
            .font(Typography.facts)
            .foregroundStyle(Palette.ink3)
          Segmented(selection: $computerRange, options: ReportRange.namedCases, small: true) { range in
            Text(verbatim: rangeLabel(range))
          }
        }
        .padding(.vertical, 4)
      }
    } header: {
      Text("Attached")
    } footer: {
      FormFootnoteMark {
        Text(
          "Logs hold no messages, code or keys, and you see what is in them before anything is sent. Reports go to the Kettu team with your Kettu account, or you can export and share locally."
        )
        if app.localMode {
          Text("Kettu cloud is off on this \(device). Tap Review to inspect the files, then export and share locally.")
        } else if !app.account.isSignedIn {
          Text("Sign in to Kettu under You to send directly, or tap Review to export and share locally.")
        }
      }
    }

    if !canSendToCloud && withCrash && !crashes.isEmpty, let shared {
      Section {
        ShareLink(item: shared) {
          Label("Share the crash report", image: .share)
        }
      }
    }
  }

  // MARK: What goes (Pre-send Review + Export & Share)

  @ViewBuilder private func review(_ bundle: PhoneBundle) -> some View {
    Section {
      ForEach(bundle.files, id: \.name) { entry in
        if let url = bundle.fileURL(named: entry.name) {
          Button {
            previewing = ReportFilePreviewItem(name: entry.name, url: url, size: entry.size)
          } label: {
            inspectableFileRow(entry.name, size: entry.size)
          }
          .buttonStyle(.plain)
        } else {
          file(entry.name, size: entry.size)
        }
      }
    } header: {
      Text("From this \(device)")
    } footer: {
      FormFootnoteMark {
        Text("\(StoredPart.bytes(bundle.size)) in all. Tap any file to inspect it before sending or exporting.")
      }
    }
    ForEach(packed, id: \.host.id) { item in
      let submittedId = submission.submittedId(forHost: item.host.id, ref: item.report.ref)
      Section {
        if let submittedId {
          HStack(spacing: 8) {
            Image(icon: .checkCircle).font(Typography.icon(16)).foregroundStyle(Palette.ok)
            Text("Sent as \(submittedId)").font(Typography.facts).foregroundStyle(Palette.ink)
            Spacer(minLength: 8)
            Button {
              UIPasteboard.general.string = submittedId
            } label: {
              Label("Copy id", image: .copy)
            }
            .buttonStyle(.secondary(.small, pill: true))
          }
        }
        ForEach(item.report.files, id: \.path) { file($0.path, size: Int64($0.size)) }
      } header: {
        Text("From \(item.host.displayName)")
      } footer: {
        FormFootnoteMark {
          let sizeText = StoredPart.bytes(Int64(item.report.size))
          if let submittedId {
            Text("\(sizeText) in all. Already sent as \(submittedId); retrying won't send it again.")
          } else if !item.host.cloudEnabled {
            Text(
              "\(sizeText) in all. Kettu cloud is off on \(item.host.displayName), so its logs are only included in Export & share."
            )
          } else if !canSendToCloud {
            Text("\(sizeText) in all, included in Export & share.")
          } else {
            Text(
              "\(sizeText) in all, sent with \(item.host.displayName)'s Kettu account and included in Export & share."
            )
          }
        }
      }
    }
    Section {
      VStack(spacing: 10) {
        if canSendToCloud {
          Button {
            send(bundle)
          } label: {
            HStack(spacing: 8) {
              if sending { ProgressView().controlSize(.small).tint(Palette.primaryInk) }
              Text("Send to Kettu")
            }
            .frame(maxWidth: .infinity)
          }
          .buttonStyle(.primary(.large, fill: true))
          .disabled(sending)
        }

        ShareLink(item: bundle.exportZip) {
          HStack(spacing: 8) {
            Image(icon: .share).font(Typography.icon(15))
            Text("Export & share")
          }
          .frame(maxWidth: .infinity)
        }
        .buttonStyle(canSendToCloud ? .secondary(.large, fill: true) : .primary(.large, fill: true))
        .disabled(sending)

        Button("Back") { backToForm(bundle) }
          .buttonStyle(.ghost(.large, fill: true))
          .disabled(sending)
      }
      .padding(.vertical, 2)
      .formBareRow()
    } footer: {
      if app.localMode {
        FormFootnoteMark {
          Text(
            "Kettu cloud is off on this \(device), so the diagnostic archive can only be exported and shared locally.")
        }
      } else if !app.account.isSignedIn {
        FormFootnoteMark {
          Text("Sign in under You to send directly to Kettu, or export and share the diagnostic archive yourself.")
        }
      }
    }
  }

  private func inspectableFileRow(_ name: String, size: Int64) -> some View {
    HStack(spacing: 10) {
      Label {
        Text(verbatim: name)
          .font(Typography.mono(13, relativeTo: .footnote))
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
          .truncationMode(.middle)
      } icon: {
        Image(icon: Self.isImageFileName(name) ? .image : .doc)
          .foregroundStyle(Palette.ink2)
      }
      Spacer(minLength: 8)
      Text(verbatim: StoredPart.bytes(size))
        .font(Typography.facts)
        .foregroundStyle(Palette.ink3)
      Image(icon: .chevronRight)
        .font(Typography.icon(12, .semibold))
        .foregroundStyle(Palette.faint)
    }
    .contentShape(Rectangle())
  }

  private func file(_ name: String, size: Int64) -> some View {
    LabeledContent {
      Text(verbatim: StoredPart.bytes(size)).font(Typography.facts)
    } label: {
      Label {
        Text(verbatim: name).font(Typography.mono(13, relativeTo: .footnote)).lineLimit(1).truncationMode(.middle)
      } icon: {
        Image(icon: Self.isImageFileName(name) ? .image : .doc)
      }
    }
  }

  private static func isImageFileName(_ name: String) -> Bool {
    ["png", "jpg", "jpeg", "heic", "heif", "webp", "gif"].contains((name as NSString).pathExtension.lowercased())
  }

  private func done(_ id: String) -> some View {
    Section {
      VStack(spacing: 8) {
        Image(icon: .checkCircle).font(Typography.icon(34)).foregroundStyle(Palette.ok)
        Text("Sent as \(id)").font(.headline)
        Text("Name this id in an issue so it can be found.")
          .font(.subheadline).foregroundStyle(Palette.ink3).multilineTextAlignment(.center)
        Button {
          UIPasteboard.general.string = id
        } label: {
          Label("Copy id", image: .copy)
        }
        .buttonStyle(.secondary(.small, pill: true))
        .padding(.top, 4)
        if !sentComputers.isEmpty {
          VStack(spacing: 6) {
            ForEach(sentComputers, id: \.hostId) { item in
              HStack(spacing: 8) {
                Text("\(item.displayName): \(item.reportId)")
                  .font(Typography.mono(12.5, relativeTo: .footnote))
                  .foregroundStyle(Palette.ink2)
                Button {
                  UIPasteboard.general.string = item.reportId
                } label: {
                  Image(icon: .copy).font(Typography.icon(13))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Palette.ink3)
                .accessibilityLabel("Copy \(item.displayName) report id")
              }
            }
          }
          .padding(.top, 8)
        }
      }
      .padding(.vertical, 12)
      .frame(maxWidth: .infinity)
    }
  }

  // MARK: Actions

  private func rangeLabel(_ range: ReportRange) -> String {
    switch range {
    case .hour: String(localized: "Last hour")
    case .today: String(localized: "Today")
    case .twoDays: String(localized: "2 days")
    case .span: String(localized: "Custom")
    }
  }

  /// Asks a computer for a draft from what it saw; when `force` is false the user's own words win,
  /// and when `force` is true (Draft again) it requests a fresh draft from the preferred online computer.
  private func drafting(force: Bool) async {
    if !force {
      guard text.isEmpty, draft == nil else { return }
    }
    let chosen = app.hostFilter.flatMap { app.host($0) }.flatMap { $0.state.isConnected ? $0 : nil }
    let host: HostModel? =
      if force {
        chosen ?? online.first
      } else {
        chosen ?? online.first(where: { !asked.contains($0.id) })
      }
    guard let host else { return }
    if !force && asked.contains(host.id) { return }
    asked.insert(host.id)
    if force { redrafting = true }
    defer { if force { redrafting = false } }
    guard
      let answer = try? await host.client.draftReport(
        origin: crash ? .crash : nil, sessionId: nil, agentId: nil, error: nil,
        language: app.language.localization),
      let written = answer.draft?.trimmingCharacters(in: .whitespacesAndNewlines), !written.isEmpty
    else { return }
    if !force && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return }
    text = written
    draft = (written, answer.agent, host.displayName)
  }

  private func loadScreenshots(_ items: [PhotosPickerItem]) async {
    defer { pickedItems = [] }
    let remaining = max(0, Self.maxScreenshots - screenshots.count)
    guard remaining > 0 else { return }
    for item in items.prefix(remaining) {
      do {
        guard let transferred = try await item.loadTransferable(type: PickedImageTransfer.self) else {
          failure = String(localized: "This picture can't be read.")
          continue
        }
        let rawBytes: Data
        switch transferred.outcome {
        case .data(let bytes):
          rawBytes = bytes
        case .tooLarge:
          failure = RemoteChannel.tooLarge
          continue
        case .unreadable:
          failure = String(localized: "This picture can't be read.")
          continue
        case .failed(let message):
          failure = message
          continue
        }
        // Re-encode to strip all EXIF, GPS, TIFF, IPTC, MakerApple, and XMP metadata before holding
        // or bundling the image (fail-closed if decoding fails).
        let prepared =
          await Task.detached(priority: .userInitiated) { () -> (SanitizedImage, UIImage?)? in
            guard let sanitized = PhotoLibraryAttachment.stripImageMetadata(from: rawBytes) else {
              return nil
            }
            let thumb: UIImage?
            if let source = CGImageSourceCreateWithData(sanitized.data as CFData, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(
                source, 0,
                [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: 180,
                ] as CFDictionary)
            {
              thumb = UIImage(cgImage: cg)
            } else {
              thumb = UIImage(data: sanitized.data)
            }
            return (sanitized, thumb)
          }.value
        guard let (sanitized, thumb) = prepared else {
          failure = String(localized: "This picture can't be read.")
          continue
        }
        screenshots.append(ScreenshotItem(data: sanitized.data, kind: sanitized.fileExtension, thumb: thumb))
      } catch {
        failure = error.localizedDescription
      }
    }
  }

  /// Leaves the look-over for the form as it was, throwing away what was packed.
  private func backToForm(_ bundle: PhoneBundle) {
    previewing = nil
    bundle.discard()
    self.bundle = nil
    packed = []
    submission.reset()
  }

  /// Packs this iPhone's part and each chosen computer's, for the user to look over.
  private func pack() {
    guard !packing else { return }
    packing = true
    submission.reset()
    sentComputers = []
    let facts = deviceFacts
    let includeLog = withLog
    let crashFiles = withCrash ? crashes : []
    let metricFiles = withMetrics ? metrics : []
    let shotList = screenshots.map { (data: $0.data, kind: $0.kind) }
    let chosenRange = computerRange
    let selectedHosts = online.filter { computers.contains($0.id) }
    Task {
      defer { packing = false }
      // Refresh each selected computer's cloud setting before building and displaying the review.
      await withTaskGroup(of: Void.self) { group in
        for host in selectedHosts {
          group.addTask { await host.refreshCloudEnabled() }
        }
      }
      var found: [(host: HostModel, report: DeviceReport)] = []
      for host in selectedHosts {
        do {
          found.append(
            (host, try await host.client.buildReport(description: description, range: chosenRange, extras: [])))
        } catch {
          failure = ReportWords.failure(error, host: host.displayName)
          return
        }
      }
      let computerArchives = found.map { (displayName: $0.host.displayName, zip: $0.report.zip) }
      let made: PhoneBundle
      do {
        made = try await Task.detached(priority: .userInitiated) {
          try PhoneBundle.make(
            device: facts,
            log: includeLog,
            crashes: crashFiles,
            metrics: metricFiles,
            screenshots: shotList,
            screenshotsAlreadySanitized: true,
            computerArchives: computerArchives,
            keepFiles: true
          )
        }.value
      } catch {
        failure = error.localizedDescription
        return
      }
      bundle?.discard()
      packed = found
      bundle = made
    }
  }

  private func send(_ bundle: PhoneBundle) {
    guard !sending, canSendToCloud else { return }
    sending = true
    Task {
      defer { sending = false }
      // Re-verify `cloudEnabled` for any not-yet-submitted computers so disabling cloud on a host
      // after packing is still honored before submitting.
      for item in packed where item.host.state.isConnected {
        if submission.submittedId(forHost: item.host.id, ref: item.report.ref) == nil {
          await item.host.refreshCloudEnabled()
        }
      }
      guard canSendToCloud else {
        failure = String(localized: "Kettu cloud is off on this \(device). Export and share locally instead.")
        return
      }
      let trackerItems = packed.map {
        PhoneReportSubmissionTracker.ComputerItem(
          hostId: $0.host.id,
          displayName: $0.host.displayName,
          reportRef: $0.report.ref,
          cloudEnabled: $0.host.cloudEnabled
        )
      }
      let pendingItems = submission.pendingCloudItems(from: trackerItems)
      let packedByHost = Dictionary(uniqueKeysWithValues: packed.map { ($0.host.id, $0) })
      for pending in pendingItems {
        guard let item = packedByHost[pending.hostId], item.host.cloudEnabled else { continue }
        do {
          let submitted = try await item.host.client.submitReport(item.report.ref)
          submission.recordSuccess(
            hostId: item.host.id,
            displayName: item.host.displayName,
            reportRef: item.report.ref,
            reportId: submitted.id
          )
        } catch {
          failure = ReportWords.failure(error, host: item.host.displayName)
          return
        }
      }
      do {
        let zipURL = bundle.zip
        let data = try await Task.detached(priority: .userInitiated) { try Data(contentsOf: zipURL) }.value
        let full = submission.fullDescription(base: description, for: trackerItems)
        let phoneId = try await app.account.submitReport(bundle: data, description: full)
        sentComputers = submission.submittedEntries(for: trackerItems)
        sent = phoneId
        if withCrash { CrashReports.shared.sent() }
        previewing = nil
        bundle.discard()
        self.bundle = nil
        packed = []
        submission.reset()
      } catch {
        failure = Self.failure(error)
      }
    }
  }

  private var deviceFacts: [String: String] {
    [
      "app": AboutView.versionAndBuild, "system": UIDevice.current.canonicalPlatform,
      "model": UIDevice.current.model, "computers": app.hosts.compactMap(\.info.version).joined(separator: ", "),
    ]
  }

  private static func failure(_ error: any Error) -> String {
    switch error {
    case let error as AccountServiceError:
      switch error.code {
      case "rate_limited": String(localized: "Too many reports for now. Try again later.")
      case "report_too_large": String(localized: "The bundle is too large to send.")
      default: String(localized: "The report wasn't sent. Try again.")
      }
    case is AccountNotSignedIn:
      String(localized: "Sign in to Kettu under You to send a report from this \(UIDevice.current.model).")
    case is AccountNetworkError: String(localized: "Couldn't reach Kettu. Try again.")
    default: error.localizedDescription
    }
  }
}

/// This iPhone's part of a report, zipped by the system as for an upload: its app, system and
/// model, this run's scrubbed log, the crash and performance reports, and up to 4 metadata-stripped
/// screenshots when chosen. When computers are also selected, `exportZip` bundles all phone files
/// alongside each computer's packed archive under `computers/`.
struct PhoneBundle {
  /// Phone-only archive uploaded to Kettu Cloud.
  let zip: URL
  /// Local export archive shared via Export & share (includes selected computers' archives when present).
  let exportZip: URL
  /// Optional retained staging directory so the user can inspect phone files before sending.
  let stagingFolder: URL?
  let files: [(name: String, size: Int64)]

  var size: Int64 { files.reduce(0) { $0 + $1.size } }

  func fileURL(named name: String) -> URL? {
    stagingFolder?.appending(path: name)
  }

  nonisolated static func make(
    device: [String: String],
    log: Bool,
    crashes: [URL],
    metrics: [URL] = [],
    screenshots: [(data: Data, kind: String)] = [],
    screenshotsAlreadySanitized: Bool = false,
    computerArchives: [(displayName: String, zip: Data)] = [],
    keepFiles: Bool = false
  ) throws -> PhoneBundle {
    let manager = FileManager.default
    let folder = manager.temporaryDirectory.appending(
      path: "kettu-report-\(UUID().uuidString)", directoryHint: .isDirectory)
    try manager.createDirectory(at: folder, withIntermediateDirectories: true)
    var committedStaging = false
    defer {
      if !committedStaging {
        try? manager.removeItem(at: folder)
      }
    }
    try JSONSerialization.data(withJSONObject: device, options: [.prettyPrinted, .sortedKeys])
      .write(to: folder.appending(path: "device.json"))
    if log {
      try Data(PhoneLog.text().utf8).write(to: folder.appending(path: "log.txt"))
      if let container = AppGroup.container,
        let diag = AppGroupFile.pushDiagnostics(in: container).read(),
        !diag.entries.isEmpty
      {
        let scrubbed = DiagnosticRedaction.scrubLog(diag.formattedText())
        try Data(scrubbed.utf8).write(to: folder.appending(path: "push-diagnostics.txt"))
      }
    }
    for crash in crashes { try manager.copyItem(at: crash, to: folder.appending(path: crash.lastPathComponent)) }
    for report in metrics { try manager.copyItem(at: report, to: folder.appending(path: report.lastPathComponent)) }
    for (index, shot) in screenshots.enumerated() {
      let bytes: Data
      let ext: String
      if screenshotsAlreadySanitized {
        bytes = shot.data
        ext = shot.kind
      } else if let sanitized = PhotoLibraryAttachment.stripImageMetadata(from: shot.data) {
        bytes = sanitized.data
        ext = sanitized.fileExtension
      } else {
        throw CocoaError(.fileReadCorruptFile)
      }
      let fileName = screenshots.count == 1 ? "screenshot.\(ext)" : "screenshot-\(index + 1).\(ext)"
      try bytes.write(to: folder.appending(path: fileName))
    }
    let names = try manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])
      .sorted { $0.lastPathComponent < $1.lastPathComponent }
    let files = names.map { url in
      (url.lastPathComponent, Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0))
    }
    let uploadZip = try zipDirectory(folder)
    let exportZip: URL
    if computerArchives.isEmpty {
      exportZip = uploadZip
    } else {
      let combinedFolder = manager.temporaryDirectory.appending(
        path: "kettu-report-export-\(UUID().uuidString)", directoryHint: .isDirectory)
      defer { try? manager.removeItem(at: combinedFolder) }
      do {
        try PhoneReportArchiveLayout.writeCombinedExportStaging(
          phoneFilesFolder: folder,
          computerArchives: computerArchives,
          to: combinedFolder
        )
        exportZip = try zipDirectory(combinedFolder)
      } catch {
        try? manager.removeItem(at: uploadZip)
        throw error
      }
    }
    if keepFiles {
      committedStaging = true
    }
    return PhoneBundle(
      zip: uploadZip,
      exportZip: exportZip,
      stagingFolder: keepFiles ? folder : nil,
      files: files
    )
  }

  private nonisolated static func zipDirectory(_ folder: URL) throws -> URL {
    let manager = FileManager.default
    var zipped: URL?
    var failure: NSError?
    var copyError: (any Error)?
    NSFileCoordinator().coordinate(readingItemAt: folder, options: .forUploading, error: &failure) { url in
      let out = manager.temporaryDirectory.appending(
        path: "kettu-report-\(Date.now.formatted(.iso8601.year().month().day()))-\(UUID().uuidString.prefix(6)).zip")
      do {
        try manager.copyItem(at: url, to: out)
        zipped = out
      } catch {
        copyError = error
      }
    }
    if let failure { throw failure }
    if let copyError { throw copyError }
    guard let zipped else { throw CocoaError(.fileWriteUnknown) }
    return zipped
  }

  func discard() {
    let manager = FileManager.default
    try? manager.removeItem(at: zip)
    if exportZip != zip {
      try? manager.removeItem(at: exportZip)
    }
    if let stagingFolder {
      try? manager.removeItem(at: stagingFolder)
    }
  }
}

/// Identifies one file inside the phone report bundle for pre-send inspection.
private struct ReportFilePreviewItem: Identifiable, Hashable {
  let name: String
  let url: URL
  let size: Int64

  var id: String { name }
}

/// Read-only sheet letting the user inspect `log.txt`, `device.json`, crash/metric JSONs, or
/// metadata-stripped screenshots before sending or exporting a report.
private struct ReportFilePreviewSheet: View {
  let item: ReportFilePreviewItem
  @Environment(\.dismiss) private var dismiss
  @State private var loaded: LoadedContent = .loading
  @State private var copied = false

  private static let maxPreviewBytes = 2 * 1024 * 1024

  private nonisolated enum LoadedContent: Sendable {
    case loading
    case image(UIImage)
    case text(lines: [String], fullText: String, truncated: Bool)
    case empty
    case failed(String)
  }

  private var isImage: Bool {
    ["png", "jpg", "jpeg", "heic", "heif", "webp", "gif"].contains((item.name as NSString).pathExtension.lowercased())
  }

  var body: some View {
    NavigationStack {
      content
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.app)
        .navigationTitle(Text(verbatim: item.name))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .cancellationAction) {
            Button("Done") { dismiss() }
          }
          if case .text(_, let fullText, _) = loaded, !fullText.isEmpty {
            ToolbarItem(placement: .topBarTrailing) {
              Button {
                UIPasteboard.general.string = fullText
                copied = true
              } label: {
                Label(copied ? "Copied" : "Copy", image: copied ? .check : .copy)
              }
            }
          }
        }
        .task(id: item.url) { await load() }
    }
  }

  @ViewBuilder private var content: some View {
    switch loaded {
    case .loading:
      ProgressView()
    case .image(let image):
      ScrollView {
        VStack(spacing: 12) {
          Image(uiImage: image)
            .resizable()
            .scaledToFit()
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
              RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Palette.line, lineWidth: 0.5)
            )
          Text("\(StoredPart.bytes(item.size)) · Location and camera metadata removed.")
            .font(Typography.facts)
            .foregroundStyle(Palette.ink3)
            .multilineTextAlignment(.center)
        }
        .padding(16)
      }
    case .text(let lines, _, let truncated):
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 3) {
          ForEach(lines.indices, id: \.self) { index in
            Text(verbatim: lines[index].isEmpty ? " " : lines[index])
              .font(Typography.mono(12, relativeTo: .caption))
              .foregroundStyle(Palette.ink)
              .frame(maxWidth: .infinity, alignment: .leading)
          }
          if truncated {
            Text("Showing the first \(StoredPart.bytes(Int64(Self.maxPreviewBytes))) of this file.")
              .font(Typography.facts)
              .foregroundStyle(Palette.ink3)
              .padding(.top, 10)
          }
        }
        .textSelection(.enabled)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
      }
    case .empty:
      Text("This file is empty.")
        .font(.subheadline)
        .foregroundStyle(Palette.ink3)
    case .failed(let message):
      Text(verbatim: message)
        .font(.subheadline)
        .foregroundStyle(Palette.ink3)
        .padding(20)
    }
  }

  private func load() async {
    let url = item.url
    let imageFile = isImage
    let maxBytes = Self.maxPreviewBytes
    loaded = await Task.detached(priority: .userInitiated) {
      if imageFile {
        guard let data = try? Data(contentsOf: url), let image = UIImage(data: data) else {
          return .failed(String(localized: "This picture can't be read."))
        }
        return .image(image)
      }
      do {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let chunk = try handle.read(upToCount: maxBytes + 1) ?? Data()
        if chunk.isEmpty { return .empty }
        let truncated = chunk.count > maxBytes
        let bounded = truncated ? chunk.prefix(maxBytes) : chunk[...]
        let text = String(decoding: bounded, as: UTF8.self)
        if text.isEmpty { return .empty }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        return .text(lines: lines, fullText: text, truncated: truncated)
      } catch {
        return .failed(error.localizedDescription)
      }
    }.value
  }
}

/// This run's records of Kettu's own log, one line each, scrubbed of private IPs, `.local`
/// hostnames, self-hosted relay URLs, tokens, emails, and user home paths before export.
enum PhoneLog {
  nonisolated static let subsystem = "sh.kettu.ios"

  nonisolated static func text() throws -> String {
    let store = try OSLogStore(scope: .currentProcessIdentifier)
    let entries = try store.getEntries(matching: NSPredicate(format: "subsystem == %@", subsystem))
    let raw = entries.compactMap { $0 as? OSLogEntryLog }
      .map { "\($0.date.ISO8601Format()) \(level($0.level)) \($0.category): \($0.composedMessage)" }
      .joined(separator: "\n")
    return DiagnosticRedaction.scrubLog(raw)
  }

  private nonisolated static func level(_ level: OSLogEntryLog.Level) -> String {
    switch level {
    case .debug: "debug"
    case .info: "info"
    case .notice: "notice"
    case .error: "error"
    case .fault: "fault"
    default: "log"
    }
  }
}
