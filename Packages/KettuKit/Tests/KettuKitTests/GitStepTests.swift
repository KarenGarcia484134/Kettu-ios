import Foundation
import Testing

@testable import KettuKit

// The next step and the progress line, by the desktop's own table and its tests
// (`src/renderer/src/features/git/next-step.test.ts`).

private let github = GitStatus.GitHubRepository(owner: "acme", repo: "app")

private func target(branch: String = "feat/x", setUpstream: Bool = false) -> GitPushTarget {
  GitPushTarget(kind: "remote", remote: "origin", branch: branch, setUpstream: setUpstream, github: github)
}

private func status(
  head: GitStatus.Head = .init(branch: "feat/x", oid: "a1", detached: false),
  upstream: GitStatus.Tracking? = .init(name: "origin/feat/x", ahead: 0, behind: 0),
  changes: GitStatus.Changes = .init(staged: 0, unstaged: 0, untracked: 0, conflicted: 0, insertions: 0, deletions: 0),
  operation: GitStatus.Operation? = nil,
  commits: [CommitSummary] = [],
  remote: GitStatus.Remote? = .init(name: "origin", url: "git@github.com:acme/app.git", github: github),
  push: GitPushTarget? = target()
) -> GitStatus {
  GitStatus(
    projectPath: "/p", repo: .init(root: "/p", gitDir: "/p/.git"), head: head, upstream: upstream,
    base: .init(name: "origin/main", ahead: 0, behind: 0), changes: changes, operation: operation, commits: commits,
    remote: remote, defaultBranch: "main", push: push, lastFetchedAt: nil, updatedAt: 0, stale: false)
}

private func run(_ name: String, _ outcome: PullRequest.CheckRun.Outcome) -> PullRequest.CheckRun {
  PullRequest.CheckRun(
    name: name, outcome: outcome, url: nil, startedAt: 1, completedAt: outcome == .pending ? nil : 2)
}

private func pr(
  state: PullRequest.State = .open,
  checks: PullRequest.Checks = .init(state: .passing, passed: 2, failed: 0, pending: 0, runs: [run("a", .passed)]),
  review: PullRequest.Review? = .approved, mergeable: PullRequest.Mergeable = .clean, mergedAt: Double? = nil
) -> PullRequest {
  PullRequest(
    url: "https://github.com/acme/app/pull/7", owner: "acme", repo: "app", number: 7, title: "feat: x", state: state,
    head: "feat/x", base: "main", checks: checks, review: review, mergeable: mergeable, updatedAt: 0, author: nil,
    createdAt: 0, mergedAt: mergedAt, closedAt: nil, additions: 0, deletions: 0, changedFiles: 0)
}

private let failing = pr(
  checks: .init(state: .failing, passed: 1, failed: 1, pending: 0, runs: [run("lint", .failed), run("test", .passed)]))

private let dirty = GitStatus.Changes(
  staged: 0, unstaged: 3, untracked: 0, conflicted: 0, insertions: 9, deletions: 2)

private func commit(_ oid: String, pushed: Bool) -> CommitSummary {
  CommitSummary(oid: oid, subject: oid, authoredAt: 0, pushed: pushed)
}

@Suite struct GitNextSteps {
  @Test func putsAStoppedOperationWithConflictsBeforeEverythingElse() {
    var changes = dirty
    changes.conflicted = 2
    let step = status(
      upstream: .init(name: "origin/feat/x", ahead: 1, behind: 3), changes: changes,
      operation: .init(kind: .rebase, step: [2, 5])
    ).nextStep(pullRequest: failing, gh: .ready)
    #expect(step.kind == .conflicts)
    #expect(step.operation == .rebase)
    #expect(step.primary?.action == .handOffConflicts)
    #expect(step.secondary?.action == .copyContinue)
  }

  @Test func asksToContinueAnOperationWhoseConflictsAreResolved() {
    let step = status(operation: .init(kind: .merge, step: nil)).nextStep(pullRequest: nil, gh: .ready)
    #expect(step.kind == .continue)
    #expect(step.primary?.action == .copyContinue)
  }

  @Test func asksForACommitBeforeADivergedBranchWhichThenCannotPush() {
    let step = status(upstream: .init(name: "origin/feat/x", ahead: 1, behind: 3), changes: dirty)
      .nextStep(pullRequest: nil, gh: .ready)
    #expect(step.kind == .commit)
    #expect(step.secondary == GitNextStep.Button(action: .commitAndPush, enabled: false, reason: .diverged))
  }

  @Test func namesACommitOnAnUnpublishedBranchAsOneThatPublishes() {
    let step = status(upstream: nil, changes: dirty, push: target(setUpstream: true))
      .nextStep(pullRequest: nil, gh: .ready)
    #expect(step.variant == "publish")
    #expect(step.values.context == "unpublished")
  }

  @Test func commitsWithTheFixWhenThePullRequestsChecksFailed() {
    let step = status(changes: dirty).nextStep(pullRequest: failing, gh: .ready)
    #expect(step.kind == .commit)
    #expect(step.values.context == "checks")
    #expect(step.values.name == "lint")
    #expect(step.values.count == 3)
  }

  @Test func hasTheAgentRebaseADivergedBranchAndPullIsOff() {
    let step = status(upstream: .init(name: "origin/feat/x", ahead: 1, behind: 3)).nextStep(pullRequest: nil, gh: .ready)
    #expect(step.kind == .diverged)
    #expect(step.primary?.action == .handOffRebase)
    #expect(step.secondary == GitNextStep.Button(action: .pull, enabled: false, reason: .diverged, count: 3))
  }

  @Test func pullsABranchThatIsOnlyBehind() {
    let step = status(upstream: .init(name: "origin/feat/x", ahead: 0, behind: 2)).nextStep(pullRequest: nil, gh: .ready)
    #expect(step.kind == .pull)
    #expect(step.primary?.action == .pull)
    #expect(step.primary?.count == 2)
  }

  @Test func pushesBeforeAPullRequestWhichWaitsForThePush() {
    let step = status(upstream: .init(name: "origin/feat/x", ahead: 2, behind: 0)).nextStep(pullRequest: nil, gh: .ready)
    #expect(step.kind == .push)
    #expect(step.primary == GitNextStep.Button(action: .push, enabled: true, count: 2))
    #expect(step.secondary == GitNextStep.Button(action: .createPr, enabled: false, reason: .pushFirst))
  }

  @Test func publishesAnUnpublishedBranchThatHasCommitsAndWaitsOnOneWithout() {
    let unpublished = status(upstream: nil, commits: [commit("c1", pushed: false)], push: target(setUpstream: true))
    #expect(unpublished.nextStep(pullRequest: nil, gh: .ready).kind == .publishBranch)
    #expect(status(upstream: nil, push: target(setUpstream: true)).nextStep(pullRequest: nil, gh: .ready).kind == .upToDate)
  }

  @Test func offersThePullRequestOnceTheBranchIsPushedThroughGitHubWhenGhCannot() {
    let ready = status().nextStep(pullRequest: nil, gh: .ready)
    #expect(ready.kind == .createPr)
    #expect(ready.primary?.action == .createPr)
    #expect(ready.secondary?.action == .openCompare)
    let signedOut = status().nextStep(pullRequest: nil, gh: .signedOut)
    #expect(signedOut.variant == "signedOut")
    #expect(signedOut.primary?.action == .openCompare)
  }

  @Test func hasNoPullRequestToOfferOnTheDefaultBranch() {
    let onMain = status(head: .init(branch: "main", oid: "a1", detached: false), push: target(branch: "main"))
    #expect(onMain.nextStep(pullRequest: nil, gh: .ready).kind == .upToDate)
  }

  @Test func handsFailingChecksToTheAgent() {
    let step = status().nextStep(pullRequest: failing, gh: .ready)
    #expect(step.kind == .fixChecks)
    #expect(step.primary?.action == .handOffFix)
    #expect(step.values.name == "lint")
  }

  @Test func waitsOnAPullRequestThatCannotMergeYetAndSaysWhy() {
    let pending = pr(checks: .init(state: .pending, passed: 1, failed: 0, pending: 1, runs: [run("a", .pending)]))
    let step = status().nextStep(pullRequest: pending, gh: .ready)
    #expect(step.kind == .waiting)
    #expect(step.variant == "checks")
    #expect(status().nextStep(pullRequest: pr(state: .draft), gh: .ready).variant == "draft")
    #expect(status().nextStep(pullRequest: pr(review: .reviewRequired), gh: .ready).variant == "review")
    #expect(status().nextStep(pullRequest: pr(mergeable: .conflicting), gh: .ready).variant == "conflicts")
  }

  @Test func mergesOnGitHubOnceChecksPassItIsApprovedAndHasNoConflicts() {
    let step = status().nextStep(pullRequest: pr(), gh: .ready)
    #expect(step.kind == .merge)
    #expect(step.primary?.action == .mergeOnGitHub)
  }

  @Test func goesBackToTheDefaultBranchAfterAMerge() {
    let merged = pr(state: .merged, mergedAt: 5)
    let step = status().nextStep(pullRequest: merged, gh: .ready)
    #expect(step.kind == .merged)
    #expect(step.primary?.action == .switchDefault)
    #expect(step.secondary?.action == .openPr)
    let onMain = status(head: .init(branch: "main", oid: "a1", detached: false))
    #expect(onMain.nextStep(pullRequest: merged, gh: .ready).primary?.action == .openPr)
  }

  @Test func publishesARepositoryWithNoRemoteAsFarAsGhLetsIt() {
    let none = status(upstream: nil, remote: nil, push: GitPushTarget(kind: "noRemote"))
    #expect(none.nextStep(pullRequest: nil, gh: .ready).primary == GitNextStep.Button(action: .publishRepo))
    #expect(
      none.nextStep(pullRequest: nil, gh: .signedOut).primary
        == GitNextStep.Button(action: .publishRepo, enabled: false, reason: .ghSignedOut))
  }

  @Test func namesNothingToDoOnADetachedHead() {
    let step = status(head: .init(branch: nil, oid: "a1", detached: true)).nextStep(pullRequest: nil, gh: nil)
    #expect(step.kind == .noBranch)
    #expect(step.variant == "detached")
    #expect(step.primary == nil)
  }

  @Test func linksToGitHubsComparePageForTheBranch() {
    #expect(
      status().compareURL?.absoluteString == "https://github.com/acme/app/compare/main...feat%2Fx?expand=1")
    #expect(status(upstream: nil, push: target(setUpstream: true)).compareURL == nil)
  }
}

@Suite struct GitProgressLine {
  @Test func countsWhatEachStepHolds() {
    let steps = status(
      upstream: .init(name: "origin/feat/x", ahead: 2, behind: 0), changes: dirty,
      commits: [commit("c1", pushed: false), commit("c2", pushed: false), commit("c3", pushed: true)]
    ).journey(pullRequest: failing, gh: .ready)
    #expect(steps.map(\.id) == [.uncommitted, .local, .pushed, .pr, .merge])
    #expect(steps.map(\.tone) == [.hold, .now, .done, .fail, .todo])
    #expect(steps.map(\.count) == [3, 2, nil, nil, nil])
    #expect(steps[2].note == .commits(1))
    #expect(steps[3].note == .checkFailed(name: "lint"))
    #expect(steps[3].label == .prNumber(7))
  }

  @Test func turnsTheFirstStepRedForConflictsAndTheThirdAmberForCommitsToPull() {
    var changes = dirty
    changes.conflicted = 2
    let steps = status(upstream: .init(name: "origin/feat/x", ahead: 1, behind: 3), changes: changes)
      .journey(pullRequest: nil, gh: .ready)
    #expect(steps[0] == GitJourneyStep(id: .uncommitted, tone: .fail, count: 2, label: .conflicts, note: .files(2)))
    #expect(steps[2] == GitJourneyStep(id: .pushed, tone: .hold, count: 3, label: .toPull, note: .commits(3)))
  }

  @Test func endsPurpleOnceThePullRequestMergedAndBlueWhenItCanMerge() {
    #expect(
      status().journey(pullRequest: pr(state: .merged, mergedAt: 9), gh: .ready)[4]
        == GitJourneyStep(id: .merge, tone: .merged, label: .merged, note: .at(9)))
    #expect(
      status().journey(pullRequest: pr(), gh: .ready)[4]
        == GitJourneyStep(id: .merge, tone: .now, label: .merge, note: .ready))
  }

  @Test func saysWhyAPullRequestIsMissingWhenGhCannotShowIt() {
    #expect(status().journey(pullRequest: nil, gh: .signedOut)[3].note == .signIn)
    #expect(status().journey(pullRequest: nil, gh: .notInstalled)[3].note == .installGh)
  }
}
