import Foundation
import KettuKit
import Observation
import Testing
import os

@Suite("SessionDisclosureStore")
struct SessionDisclosureStoreTests {
  @Test @MainActor func untouchedToolFollowsDefaultOpenAndManualTogglePersists() {
    let store = SessionDisclosureStore()

    // Untouched tool follows dynamic defaultOpen (e.g. running -> failed auto-expands).
    #expect(!store.isToolExpanded("tool-1", defaultOpen: false))
    #expect(store.isToolExpanded("tool-1", defaultOpen: true))

    // Manually collapsing a failed tool persists across subsequent defaultOpen == true checks.
    store.toggleToolExpanded("tool-1", defaultOpen: true)
    #expect(!store.isToolExpanded("tool-1", defaultOpen: true))
    #expect(!store.isToolExpanded("tool-1", defaultOpen: false))

    // Manually expanding again flips back to open.
    store.toggleToolExpanded("tool-1", defaultOpen: true)
    #expect(store.isToolExpanded("tool-1", defaultOpen: false))
  }

  @Test @MainActor func workGroupDefaultsClosedAndTogglesIndependently() {
    let store = SessionDisclosureStore()

    #expect(!store.isWorkExpanded("work:1"))
    store.toggleWorkExpanded("work:1")
    #expect(store.isWorkExpanded("work:1"))
    #expect(!store.isWorkExpanded("work:2"))

    store.toggleWorkExpanded("work:1")
    #expect(!store.isWorkExpanded("work:1"))
  }

  @Test @MainActor func togglingOneToolDoesNotInvalidateSiblingToolsOrWorkGroups() {
    let store = SessionDisclosureStore()

    let tool1Changed = OSAllocatedUnfairLock(initialState: false)
    let tool2Changed = OSAllocatedUnfairLock(initialState: false)
    let work1Changed = OSAllocatedUnfairLock(initialState: false)

    withObservationTracking {
      _ = store.isToolExpanded("tool-1", defaultOpen: false)
    } onChange: {
      tool1Changed.withLock { $0 = true }
    }

    withObservationTracking {
      _ = store.isToolExpanded("tool-2", defaultOpen: false)
    } onChange: {
      tool2Changed.withLock { $0 = true }
    }

    withObservationTracking {
      _ = store.isWorkExpanded("work:1")
    } onChange: {
      work1Changed.withLock { $0 = true }
    }

    store.toggleToolExpanded("tool-1", defaultOpen: false)

    #expect(tool1Changed.withLock { $0 })
    #expect(!tool2Changed.withLock { $0 })
    #expect(!work1Changed.withLock { $0 })
  }

  @Test @MainActor func togglingOneWorkGroupDoesNotInvalidateSiblingWorkGroupsOrTools() {
    let store = SessionDisclosureStore()

    let work1Changed = OSAllocatedUnfairLock(initialState: false)
    let work2Changed = OSAllocatedUnfairLock(initialState: false)
    let tool1Changed = OSAllocatedUnfairLock(initialState: false)

    withObservationTracking {
      _ = store.isWorkExpanded("work:1")
    } onChange: {
      work1Changed.withLock { $0 = true }
    }

    withObservationTracking {
      _ = store.isWorkExpanded("work:2")
    } onChange: {
      work2Changed.withLock { $0 = true }
    }

    withObservationTracking {
      _ = store.isToolExpanded("tool-1", defaultOpen: false)
    } onChange: {
      tool1Changed.withLock { $0 = true }
    }

    store.toggleWorkExpanded("work:1")

    #expect(work1Changed.withLock { $0 })
    #expect(!work2Changed.withLock { $0 })
    #expect(!tool1Changed.withLock { $0 })
  }
}
