-- MilesWeb primary store (MySQL 8 / MariaDB 10.5+).
-- Firestore-compatible paths keep the migration lossless while domain pages move.
CREATE TABLE IF NOT EXISTS fsm_schema_migrations (
  version INT UNSIGNED NOT NULL PRIMARY KEY,
  checksum CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
  applied_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS fsm_documents (
  path_hash BINARY(32) NOT NULL PRIMARY KEY,
  document_path VARCHAR(1024) NOT NULL,
  collection_path VARCHAR(512) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NOT NULL,
  collection_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NOT NULL,
  document_id VARCHAR(512) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NOT NULL,
  owner_uid VARCHAR(128) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NULL,
  document_json JSON NOT NULL,
  payload_sha256 CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
  revision BIGINT UNSIGNED NOT NULL DEFAULT 1,
  is_deleted TINYINT(1) NOT NULL DEFAULT 0,
  created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
  updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3),
  UNIQUE KEY uq_fsm_document_path_hash (path_hash),
  KEY ix_fsm_documents_collection_owner (collection_name, owner_uid, is_deleted, updated_at),
  KEY ix_fsm_documents_collection_path (collection_path(160), is_deleted, updated_at),
  KEY ix_fsm_documents_owner (owner_uid, collection_name, is_deleted, updated_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS fsm_document_readers (
  path_hash BINARY(32) NOT NULL,
  reader_uid VARCHAR(128) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NOT NULL,
  PRIMARY KEY (path_hash, reader_uid),
  KEY ix_fsm_document_readers_user (reader_uid, path_hash),
  CONSTRAINT fk_fsm_document_reader_document FOREIGN KEY (path_hash)
    REFERENCES fsm_documents(path_hash) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Active and archived account names remain unique in the primary store.
CREATE TABLE IF NOT EXISTS fsm_username_index (
  user_uid VARCHAR(128) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NOT NULL PRIMARY KEY,
  username_key VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NOT NULL,
  UNIQUE KEY uq_fsm_username_key (username_key)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS fsm_employee_code_index (
  user_uid VARCHAR(128) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NOT NULL PRIMARY KEY,
  employee_code_key VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NOT NULL,
  UNIQUE KEY uq_fsm_employee_code_key (employee_code_key)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Firebase password hashes are imported here during the identity migration.
-- The SCRYPT project parameters are held separately from this row set so the
-- verifier can be rotated without rewriting each account record.
CREATE TABLE IF NOT EXISTS fsm_auth_credentials (
  user_uid VARCHAR(128) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NOT NULL PRIMARY KEY,
  username_key VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NOT NULL,
  auth_email VARCHAR(320) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NULL,
  password_hash_b64 VARCHAR(512) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
  password_salt_b64 VARCHAR(256) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
  custom_claims_json JSON NOT NULL,
  disabled TINYINT(1) NOT NULL DEFAULT 0,
  credential_scheme VARCHAR(32) CHARACTER SET ascii COLLATE ascii_bin NOT NULL DEFAULT 'firebase-scrypt',
  failed_login_count SMALLINT UNSIGNED NOT NULL DEFAULT 0,
  locked_until DATETIME(3) NULL,
  last_login_at DATETIME(3) NULL,
  created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
  updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3),
  UNIQUE KEY uq_fsm_auth_username (username_key),
  UNIQUE KEY uq_fsm_auth_email (auth_email),
  KEY ix_fsm_auth_lockout (locked_until, failed_login_count)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS fsm_auth_sessions (
  token_hash BINARY(32) NOT NULL PRIMARY KEY,
  user_uid VARCHAR(128) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NOT NULL,
  session_id CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
  platform VARCHAR(24) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
  device_id CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NULL,
  device_session_id CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NULL,
  expires_at DATETIME(3) NOT NULL,
  revoked_at DATETIME(3) NULL,
  created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
  last_seen_at DATETIME(3) NULL,
  UNIQUE KEY uq_fsm_auth_session_id (session_id),
  KEY ix_fsm_auth_sessions_user_active (user_uid, revoked_at, expires_at),
  KEY ix_fsm_auth_sessions_expiry (expires_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Durable idempotency ledger. A phone event is acknowledged only after this
-- row and its materialized document have committed in the same transaction.
CREATE TABLE IF NOT EXISTS fsm_sync_events (
  event_id VARCHAR(180) CHARACTER SET ascii COLLATE ascii_bin NOT NULL PRIMARY KEY,
  actor_uid VARCHAR(128) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NOT NULL,
  event_type VARCHAR(64) NOT NULL,
  client_created_at DATETIME(3) NULL,
  received_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
  payload_json JSON NOT NULL,
  result_path VARCHAR(1024) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NULL,
  KEY ix_fsm_sync_events_actor_time (actor_uid, received_at),
  KEY ix_fsm_sync_events_type_time (event_type, received_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- High-volume location columns are indexed separately, and the complete original
-- event remains in fsm_documents for audit and forward-compatible fields.
CREATE TABLE IF NOT EXISTS employee_location_events (
  path_hash BINARY(32) NOT NULL PRIMARY KEY,
  employee_uid VARCHAR(128) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NOT NULL,
  event_id VARCHAR(180) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
  work_date DATE NULL,
  captured_at DATETIME(3) NULL,
  received_at DATETIME(3) NOT NULL,
  latitude DECIMAL(10,7) NOT NULL,
  longitude DECIMAL(10,7) NOT NULL,
  accuracy_meters DECIMAL(9,2) NULL,
  source VARCHAR(32) NOT NULL,
  network_status VARCHAR(24) NULL,
  KEY ix_location_employee_time (employee_uid, captured_at),
  KEY ix_location_workday_time (employee_uid, work_date, captured_at),
  UNIQUE KEY uq_location_employee_event (employee_uid, event_id),
  CONSTRAINT fk_location_document FOREIGN KEY (path_hash)
    REFERENCES fsm_documents(path_hash) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS fsm_audit_events (
  audit_id VARCHAR(180) CHARACTER SET ascii COLLATE ascii_bin NOT NULL PRIMARY KEY,
  actor_uid VARCHAR(128) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NOT NULL,
  action VARCHAR(100) NOT NULL,
  target_path VARCHAR(1024) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NULL,
  before_json JSON NULL,
  after_json JSON NULL,
  reason VARCHAR(2000) NULL,
  occurred_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
  KEY ix_fsm_audit_target_time (target_path(160), occurred_at),
  KEY ix_fsm_audit_actor_time (actor_uid, occurred_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS fsm_migration_conflicts (
  path_hash BINARY(32) NOT NULL PRIMARY KEY,
  document_path VARCHAR(1024) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NOT NULL,
  source_sha256 CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
  existing_sha256 CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NULL,
  detected_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
  resolved_at DATETIME(3) NULL,
  KEY ix_fsm_migration_conflicts_open (resolved_at, detected_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

INSERT IGNORE INTO fsm_schema_migrations(version, checksum)
VALUES (1, SHA2('echelbee-fsm-mysql-schema-v1', 256));

-- Keep Firestore identifiers and collection paths case-sensitive. Version 2
-- upgrades databases initialized by earlier builds without changing records.
ALTER TABLE fsm_documents
  MODIFY collection_path VARCHAR(512) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NOT NULL,
  MODIFY collection_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NOT NULL,
  MODIFY document_id VARCHAR(512) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NOT NULL,
  MODIFY owner_uid VARCHAR(128) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NULL;
ALTER TABLE fsm_document_readers
  MODIFY reader_uid VARCHAR(128) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NOT NULL;
ALTER TABLE fsm_sync_events
  MODIFY event_id VARCHAR(180) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
  MODIFY actor_uid VARCHAR(128) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NOT NULL,
  MODIFY result_path VARCHAR(1024) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NULL;
ALTER TABLE employee_location_events
  MODIFY employee_uid VARCHAR(128) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NOT NULL,
  MODIFY event_id VARCHAR(180) CHARACTER SET ascii COLLATE ascii_bin NOT NULL;
ALTER TABLE fsm_audit_events
  MODIFY audit_id VARCHAR(180) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
  MODIFY actor_uid VARCHAR(128) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NOT NULL,
  MODIFY target_path VARCHAR(1024) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NULL;
ALTER TABLE fsm_migration_conflicts
  MODIFY document_path VARCHAR(1024) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NOT NULL;
INSERT IGNORE INTO fsm_schema_migrations(version, checksum)
VALUES (2, SHA2('echelbee-fsm-mysql-schema-v2-case-sensitive-identifiers', 256));
