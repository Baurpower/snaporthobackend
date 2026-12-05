import Fluent
import Vapor

final class NotificationPilotEnrollment: Model, @unchecked Sendable {
    static let schema = "notification_pilot_enrollments"
    static let defaultDatabase: DatabaseID? = .notifications

    @ID(key: .id) var id: UUID?
    @Field(key: "user_id") var userId: UUID
    @Field(key: "pilot_key") var pilotKey: String
    @Field(key: "arm") var arm: Arm
    @Field(key: "status") var status: Status
    @Field(key: "assignment_bucket") var assignmentBucket: Double
    @Field(key: "eligibility_snapshot") var eligibilitySnapshot: [String: String]
    @Timestamp(key: "enrolled_at", on: .create) var enrolledAt: Date?
    @OptionalField(key: "eligibility_checked_at") var eligibilityCheckedAt: Date?
    @OptionalField(key: "first_send_at") var firstSendAt: Date?
    @OptionalField(key: "last_send_at") var lastSendAt: Date?
    @OptionalField(key: "withdrawn_at") var withdrawnAt: Date?
    @OptionalField(key: "withdrawal_reason") var withdrawalReason: String?

    init() {}

    init(userId: UUID, pilotKey: String, arm: Arm, assignmentBucket: Double,
         eligibilitySnapshot: [String: String] = [:], status: Status = .enrolled,
         eligibilityCheckedAt: Date = Date()) {
        self.userId = userId
        self.pilotKey = pilotKey
        self.arm = arm
        self.status = status
        self.assignmentBucket = assignmentBucket
        self.eligibilitySnapshot = eligibilitySnapshot
        self.eligibilityCheckedAt = eligibilityCheckedAt
    }

    enum Arm: String, Codable, Sendable { case treatment, holdout }
    enum Status: String, Codable, Sendable { case enrolled, paused, withdrawn, completed }
}
