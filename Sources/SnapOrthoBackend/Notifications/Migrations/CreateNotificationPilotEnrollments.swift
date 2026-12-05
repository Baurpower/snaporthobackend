import Fluent
import FluentPostgresDriver

struct CreateNotificationPilotEnrollments: AsyncMigration {
    func prepare(on database: any Database) async throws {
        try await database.schema("notification_pilot_enrollments")
            .id()
            .field("user_id", .uuid, .required)
            .field("pilot_key", .string, .required)
            .field("arm", .string, .required)
            .field("status", .string, .required, .sql(.default("enrolled")))
            .field("assignment_bucket", .double, .required)
            .field("eligibility_snapshot", .json, .required)
            .field("enrolled_at", .datetime)
            .field("eligibility_checked_at", .datetime)
            .field("first_send_at", .datetime)
            .field("last_send_at", .datetime)
            .field("withdrawn_at", .datetime)
            .field("withdrawal_reason", .string)
            .unique(on: "pilot_key", "user_id")
            .constraint(.sql(raw: "CHECK (arm IN ('treatment','holdout'))"))
            .constraint(.sql(raw: "CHECK (status IN ('enrolled','paused','withdrawn','completed'))"))
            .constraint(.sql(raw: "CHECK (assignment_bucket >= 0 AND assignment_bucket < 1)"))
            .create()
        if let pg = database as? any PostgresDatabase {
            try await pg.sql().raw("ALTER TABLE notification_pilot_enrollments ALTER COLUMN eligibility_snapshot SET DEFAULT '{}'::jsonb").run()
            try await pg.sql().raw("CREATE INDEX idx_npe_pilot_arm_status ON notification_pilot_enrollments (pilot_key, arm, status)").run()
            try await pg.sql().raw("ALTER TABLE notification_pilot_enrollments ENABLE ROW LEVEL SECURITY").run()
            try await pg.sql().raw("""
                DO $$ BEGIN
                  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN
                    REVOKE ALL ON notification_pilot_enrollments FROM anon;
                  END IF;
                  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN
                    REVOKE ALL ON notification_pilot_enrollments FROM authenticated;
                  END IF;
                END $$
                """).run()
        }
    }

    func revert(on database: any Database) async throws {
        try await database.schema("notification_pilot_enrollments").delete()
    }
}
