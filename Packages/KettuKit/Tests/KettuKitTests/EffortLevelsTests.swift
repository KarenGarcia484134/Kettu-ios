import Testing

@testable import KettuKit

private func makeEffortOption(
  name: String = "Thinking",
  value: String = "high",
  choices: [ConfigOption.Choice]?
) -> ConfigOption {
  ConfigOption(
    id: "effort",
    name: name,
    description: nil,
    category: .thoughtLevel,
    type: "select",
    value: .string(value),
    choices: choices,
    idleOnly: nil
  )
}

struct EffortLevelsTests {
  @Test func stripsUniformPiThinkingHeadingPrefix() {
    let option = makeEffortOption(
      name: "Thinking",
      value: "xhigh",
      choices: [
        .init(value: "low", name: "Thinking: low"),
        .init(value: "medium", name: "Thinking: medium"),
        .init(value: "high", name: "Thinking: high"),
        .init(value: "xhigh", name: "Thinking: xhigh"),
        .init(value: "max", name: "Thinking: max"),
      ]
    )

    let dial = option.effortDial
    #expect(dial.stops.map(\.value) == ["low", "medium", "high", "xhigh", "max"])
    #expect(dial.stops.map(\.name) == ["low", "medium", "high", "xhigh", "max"])
    #expect(dial.stops.allSatisfy { !$0.isDefault })
    #expect(dial.shown == "xhigh")
    #expect(option.shownEffortName == "xhigh")
    #expect(option.effortDisplayName(for: "medium") == "medium")
  }

  @Test func stripsHeadingCaseInsensitivelyAndEscapesRegexMetacharacters() {
    let option = makeEffortOption(
      name: "Thinking (Beta) [v2.0]+?",
      value: "high",
      choices: [
        .init(value: "low", name: "thinking (beta) [v2.0]+?: low"),
        .init(value: "medium", name: "THINKING (BETA) [V2.0]+? :  medium"),
        .init(value: "high", name: "Thinking (Beta) [v2.0]+?:high"),
      ]
    )

    #expect(option.effortStops.map(\.name) == ["low", "medium", "high"])
    #expect(option.shownEffortName == "high")
  }

  @Test func leavesNonUniformPrefixesUntouched() {
    let option = makeEffortOption(
      name: "Thinking",
      value: "low",
      choices: [
        .init(value: "low", name: "Thinking: low"),
        .init(value: "medium", name: "Thinking: medium"),
        .init(value: "high", name: "High"),
      ]
    )

    #expect(option.effortStops.map(\.name) == ["Thinking: low", "Thinking: medium", "High"])
    #expect(option.shownEffortName == "Thinking: low")
  }

  @Test func leavesChoicesUntouchedWhenHeadingIsEmptyOrRemainderIsEmpty() {
    let emptyHeading = makeEffortOption(
      name: "",
      value: "low",
      choices: [
        .init(value: "low", name: ": low"),
        .init(value: "high", name: ": high"),
      ]
    )
    #expect(emptyHeading.effortStops.map(\.name) == [": low", ": high"])

    let emptyRemainder = makeEffortOption(
      name: "Thinking",
      value: "low",
      choices: [
        .init(value: "low", name: "Thinking: low"),
        .init(value: "blank", name: "Thinking:   "),
      ]
    )
    #expect(emptyRemainder.effortStops.map(\.name) == ["Thinking: low", "Thinking:   "])
  }

  @Test func simplifiesDefaultQualifiersPutsDefaultFirstAndHidesDefaultInShownName() {
    let asciiDefault = makeEffortOption(
      name: "Thinking",
      value: "default",
      choices: [
        .init(value: "low", name: "Thinking: low"),
        .init(value: "high", name: "Thinking: high"),
        .init(value: "default", name: "Default (High)"),
      ]
    )

    let dial = asciiDefault.effortDial
    #expect(dial.stops == [
      EffortStop(value: "default", name: "Default", isDefault: true),
      EffortStop(value: "low", name: "low", isDefault: false),
      EffortStop(value: "high", name: "high", isDefault: false),
    ])
    #expect(dial.shown == "default")
    #expect(asciiDefault.shownEffortName == nil)
    #expect(asciiDefault.shownEffortName(for: "high") == "high")
    #expect(asciiDefault.effortDisplayName(for: "default") == "Default")
    #expect(asciiDefault.effortDisplayName(for: "high") == "high")

    let fullwidthDefault = makeEffortOption(
      name: "Effort",
      value: "auto",
      choices: [
        .init(value: "low", name: "Low"),
        .init(value: "auto", name: "Default\u{FF08}\u{9AD8}\u{FF09}"),
        .init(value: "high", name: "High"),
      ]
    )

    #expect(fullwidthDefault.effortStops == [
      EffortStop(value: "auto", name: "Default", isDefault: true),
      EffortStop(value: "low", name: "Low", isDefault: false),
      EffortStop(value: "high", name: "High", isDefault: false),
    ])
    #expect(fullwidthDefault.shownEffortName == nil)
    #expect(fullwidthDefault.shownEffortName(for: "low") == "Low")
    #expect(fullwidthDefault.effortDisplayName(for: "auto") == "Default")
  }

  @Test func detectsDefaultChoicesWithWordBoundaryAndPreservesNonEmptyNameFallback() {
    #expect(ConfigOption.isDefaultChoice(.init(value: "DEFAULT", name: "Auto")))
    #expect(ConfigOption.isDefaultChoice(.init(value: "auto", name: "Default")))
    #expect(ConfigOption.isDefaultChoice(.init(value: "auto", name: "Default (Medium)")))
    #expect(ConfigOption.isDefaultChoice(.init(value: "auto", name: "default\u{FF08}\u{4E2D}\u{FF09}")))
    #expect(!ConfigOption.isDefaultChoice(.init(value: "defaulted", name: "Defaulted")))
    #expect(!ConfigOption.isDefaultChoice(.init(value: "high", name: "High")))

    let parenOnlyDefault = makeEffortOption(
      name: "Effort",
      value: "default",
      choices: [
        .init(value: "default", name: "(High)"),
        .init(value: "high", name: "High"),
      ]
    )
    #expect(parenOnlyDefault.effortStops.first == EffortStop(value: "default", name: "(High)", isDefault: true))
  }

  @Test func fallsBackToDefaultOrMiddleStopWhenSelectedValueIsMissing() {
    let withDefault = makeEffortOption(
      name: "Thinking",
      value: "stale",
      choices: [
        .init(value: "low", name: "Thinking: low"),
        .init(value: "high", name: "Thinking: high"),
        .init(value: "default", name: "Default (High)"),
      ]
    )
    #expect(withDefault.effortDial.shown == "default")
    #expect(withDefault.shownEffortName == nil)
    #expect(withDefault.effortDisplayName(for: "stale") == "stale")

    let oddLevels = makeEffortOption(
      name: "Thinking",
      value: "stale",
      choices: [
        .init(value: "low", name: "Thinking: low"),
        .init(value: "medium", name: "Thinking: medium"),
        .init(value: "high", name: "Thinking: high"),
        .init(value: "xhigh", name: "Thinking: xhigh"),
        .init(value: "max", name: "Thinking: max"),
      ]
    )
    #expect(oddLevels.effortDial.shown == "high")
    #expect(oddLevels.shownEffortName == "high")

    let evenLevels = makeEffortOption(
      name: "Thinking",
      value: "stale",
      choices: [
        .init(value: "low", name: "Thinking: low"),
        .init(value: "medium", name: "Thinking: medium"),
        .init(value: "high", name: "Thinking: high"),
        .init(value: "max", name: "Thinking: max"),
      ]
    )
    #expect(evenLevels.effortDial.shown == "medium")
    #expect(evenLevels.shownEffortName == "medium")

    let emptyOption = makeEffortOption(name: "Thinking", value: "high", choices: nil)
    #expect(emptyOption.effortStops.isEmpty)
    #expect(emptyOption.effortDial.shown == nil)
    #expect(emptyOption.shownEffortName == nil)
    #expect(emptyOption.effortDisplayName(for: "high") == "high")
  }
}
