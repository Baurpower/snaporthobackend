import Fluent
import Foundation

enum GrowthNotificationEligibility {
    static let rollingCap: TimeInterval = 7 * 24 * 60 * 60

    static func hasSuccessfulGrowthSend(
        userId: UUID,
        since cutoff: Date,
        db: any Database
    ) async throws -> Bool {
        try await NotificationDeliveryAttempt.query(on: db)
            .filter(\.$userId == userId)
            .filter(\.$status == .sent)
            .filter(\.$category != NotificationCategory.system.rawValue)
            .filter(\.$sentAt >= cutoff)
            .count() > 0
    }

    static func isTreatmentUser(userId: UUID, pilotKey: String, db: any Database) async throws -> Bool {
        try await NotificationPilotEnrollment.query(on: db)
            .filter(\.$userId == userId)
            .filter(\.$pilotKey == pilotKey)
            .filter(\.$arm == .treatment)
            .filter(\.$status == .enrolled)
            .count() > 0
    }
}
