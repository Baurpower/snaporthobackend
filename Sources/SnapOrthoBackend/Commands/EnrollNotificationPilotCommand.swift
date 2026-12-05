import Vapor
import Fluent
import FluentPostgresDriver

struct EnrollNotificationPilotCommand: AsyncCommand {
    static let name = "enroll-notification-pilot"

    struct Signature: CommandSignature {
        @Option(name: "pilot-key", help: "Immutable experiment key, for example engagement_push_v1_2026_08.")
        var pilotKey: String?
        @Flag(name: "commit", help: "Write the frozen 80 treatment / 20 holdout cohort.")
        var commit: Bool
    }

    var help: String { "Select exactly 100 fresh eligible users and freeze an 80/20 push pilot cohort. Dry-run by default." }

    private struct UserRow: Decodable { let userId: UUID }

    func run(using context: CommandContext, signature: Signature) async throws {
        guard let pilotKey = signature.pilotKey?.trimmingCharacters(in: .whitespacesAndNewlines),
              !pilotKey.isEmpty else {
            throw Abort(.badRequest, reason: "--pilot-key is required")
        }
        let db = context.application.db(.notifications)
        guard let postgres = db as? any PostgresDatabase else {
            throw Abort(.failedDependency, reason: "Pilot enrollment requires Postgres")
        }
        if try await NotificationPilotEnrollment.query(on: db).filter(\.$pilotKey == pilotKey).count() > 0 {
            throw Abort(.conflict, reason: "This pilot key already has a frozen cohort")
        }

        let rows = try await postgres.sql().raw("""
            SELECT DISTINCT t.user_id AS "userId"
            FROM user_device_tokens t
            JOIN user_profiles p ON p.user_id = t.user_id
            LEFT JOIN notification_user_state s ON s.user_id = t.user_id
            WHERE t.user_id IS NOT NULL
              AND t.environment = 'production'
              AND t.invalidated_at IS NULL
              AND t.receive_notifications = true
              AND t.last_seen_at >= now() - interval '90 days'
              AND COALESCE(s.is_holdout, false) = false
              AND COALESCE(s.is_all_growth_holdout, false) = false
              AND NOT EXISTS (
                SELECT 1 FROM notification_delivery_attempts a
                WHERE a.user_id = t.user_id AND a.status = 'sent' AND a.category <> 'system'
                  AND a.sent_at >= now() - interval '7 days'
              )
            """).all(decoding: UserRow.self)

        let ranked = rows.map(\.userId).sorted {
            HoldoutAssignment.bucket(for: $0) < HoldoutAssignment.bucket(for: $1)
        }
        guard ranked.count >= 100 else {
            throw Abort(.conflict, reason: "Only \(ranked.count) users meet the 90-day eligibility gate; 100 are required")
        }
        let selected = Array(ranked.prefix(100))
        context.application.logger.info("pilot_enrollment key=\(pilotKey) eligible=\(ranked.count) selected=100 treatment=80 holdout=20 commit=\(signature.commit)")
        guard signature.commit else { return }

        try await db.transaction { transaction in
            for (index, userId) in selected.enumerated() {
                let enrollment = NotificationPilotEnrollment(
                    userId: userId,
                    pilotKey: pilotKey,
                    arm: index < 20 ? .holdout : .treatment,
                    assignmentBucket: HoldoutAssignment.bucket(for: userId),
                    eligibilitySnapshot: ["token_freshness_days": "90", "apns_environment": "production"]
                )
                try await enrollment.create(on: transaction)
            }
        }
    }
}
