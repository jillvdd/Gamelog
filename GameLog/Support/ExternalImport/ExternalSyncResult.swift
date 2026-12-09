import Foundation

/// Outcome of one invocation. Only completed sources advance their freshness dates.
struct ExternalSyncResult: Equatable {
    var summary = ImportSummary()
    var error: ExternalAPIError?
    var skippedBecauseInFlight = false
    var trophyUnavailable = false
    var playtimeUnavailable = false
    var prunedGames = 0
    var supersededRecords = 0
    var interrupted = false
    var titlesIncomplete = false

    var skipped: Bool { skippedBecauseInFlight || interrupted }
    var partial: Bool { error == nil && !skipped && (titlesIncomplete || trophyUnavailable || playtimeUnavailable) }
    var isSuccess: Bool { error == nil && !skipped && !partial }
    var errorKind: AccountSyncErrorKind? { error?.syncErrorKind }
    var isRetryable: Bool { error?.isRetryable ?? partial }

    func updateSourceDates(on account: LinkedAccount, at now: Date) {
        guard !skipped, error == nil else { return }
        account.lastSyncAt = now
        account.lastTitlesIncomplete = titlesIncomplete
        account.lastTrophiesIncomplete = trophyUnavailable
        account.lastPlaytimeIncomplete = playtimeUnavailable
        if !titlesIncomplete { account.lastTitlesSyncAt = now }
        if account.provider == .playstation && !trophyUnavailable { account.lastTrophySyncAt = now }
        if account.provider == .xbox && !playtimeUnavailable && !titlesIncomplete { account.lastPlaytimeSyncAt = now }
    }
}
