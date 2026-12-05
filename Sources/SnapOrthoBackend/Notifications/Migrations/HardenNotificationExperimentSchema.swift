import Fluent
import FluentPostgresDriver

struct HardenNotificationExperimentSchema: AsyncMigration {
    func prepare(on database: any Database) async throws {
        guard let pg = database as? any PostgresDatabase else { return }
        try await pg.sql().raw("""
            DO $$ DECLARE constraint_name text;
            BEGIN
              SELECT c.conname INTO constraint_name
              FROM pg_constraint c
              WHERE c.conrelid = 'notification_candidates'::regclass
                AND c.contype = 'c'
                AND pg_get_constraintdef(c.oid) LIKE '%status%'
              LIMIT 1;
              IF constraint_name IS NOT NULL THEN
                EXECUTE format('ALTER TABLE notification_candidates DROP CONSTRAINT %I', constraint_name);
              END IF;
            END $$
            """).run()
        try await pg.sql().raw("ALTER TABLE notification_candidates ADD CONSTRAINT notification_candidates_status_check CHECK (status IN ('pending','processing','sent','failed','skipped','expired','superseded','cooldown_blocked'))").run()
        try await pg.sql().raw("CREATE UNIQUE INDEX IF NOT EXISTS idx_ni_delivery_action_unique ON notification_interactions (delivery_attempt_id, action)").run()
        try await pg.sql().raw("ALTER TABLE notification_interactions ENABLE ROW LEVEL SECURITY").run()
        try await pg.sql().raw("""
            DO $$ BEGIN
              IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN
                REVOKE ALL ON notification_interactions FROM anon;
              END IF;
              IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN
                REVOKE ALL ON notification_interactions FROM authenticated;
              END IF;
            END $$
            """).run()
        try await pg.sql().raw("CREATE INDEX IF NOT EXISTS idx_nda_growth_cap ON notification_delivery_attempts (user_id, sent_at DESC) WHERE status = 'sent' AND category <> 'system'").run()
    }

    func revert(on database: any Database) async throws {
        guard let pg = database as? any PostgresDatabase else { return }
        try await pg.sql().raw("DROP INDEX IF EXISTS idx_nda_growth_cap").run()
        try await pg.sql().raw("DROP INDEX IF EXISTS idx_ni_delivery_action_unique").run()
    }
}
