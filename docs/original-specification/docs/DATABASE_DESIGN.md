# Ech El Bee Field Management System - Database Design

## 1. Overview

This document defines the PostgreSQL database schema for the Ech El Bee Field Management System. The schema is designed following normalization principles (3NF) with strategic denormalization for performance-critical queries. All tables include audit fields (created_at, updated_at, created_by, updated_by) and soft delete support where appropriate.

## 2. Entity Relationship Diagram (Textual)

```
USERS -- USER_ROLES -- ROLES -- ROLE_PERMISSIONS -- PERMISSIONS
       |
       +-- EMPLOYEES (1:1 with USERS)
                |
                +-- EMPLOYEE_DEVICES
                +-- DOCUMENTS
                +-- SERVICE_CALLS (as technician)
                +-- ATTENDANCE
                +-- LEAVE_APPLICATIONS
                +-- PAYROLL_RECORDS
                +-- GPS_LOCATIONS

CUSTOMERS -- CUSTOMER_MACHINES -- SERVICE_CALLS
                              |
                              +-- SERVICE_CALL_ASSIGNMENTS
                              +-- SERVICE_CALL_REPORTS
                              +-- SERVICE_CALL_ATTACHMENTS

LEAVE_TYPES -- LEAVE_TRANSACTIONS

HOLIDAY_CALENDAR

SALARY_STRUCTURES -- SALARY_COMPONENTS
       |
       +-- SALARY_REVISIONS
       +-- PAYROLL_RECORDS -- PAYROLL_EARNINGS
                              +-- PAYROLL_DEDUCTIONS
                              +-- PAYROLL_ADJUSTMENTS
                              +-- SALARY_SLIPS

GEOFENCES -- LOCATION_ALERTS

NOTIFICATIONS -- NOTIFICATION_TEMPLATES
       |
       +-- EMAIL_LOGS

APPLICATION_SETTINGS

AUDIT_LOGS
```

## 3. Table Definitions

### 3.1 Core Tables

#### users
| Column | Type | Constraints | Description |
|--------|------|-------------|-------------|
| id | UUID | PK, DEFAULT gen_random_uuid() | Primary key |
| email | VARCHAR(255) | UNIQUE, NOT NULL | Login email |
| password_hash | VARCHAR(255) | NOT NULL | bcrypt hash |
| full_name | VARCHAR(255) | NOT NULL | Display name |
| phone | VARCHAR(20) | | Contact phone |
| avatar_url | VARCHAR(500) | | Profile photo URL |
| is_active | BOOLEAN | DEFAULT true | Account status |
| last_login_at | TIMESTAMPTZ | | Last login timestamp |
| failed_login_attempts | INTEGER | DEFAULT 0 | For lockout |
| locked_until | TIMESTAMPTZ | | Lockout expiry |
| mfa_secret | VARCHAR(255) | | TOTP secret (future) |
| mfa_enabled | BOOLEAN | DEFAULT false | MFA status |
| created_at | TIMESTAMPTZ | DEFAULT now() | Audit |
| updated_at | TIMESTAMPTZ | DEFAULT now() | Audit |
| created_by | UUID | FK -> users.id | Audit |
| updated_by | UUID | FK -> users.id | Audit |
| deleted_at | TIMESTAMPTZ | | Soft delete |

#### roles
| Column | Type | Constraints | Description |
|--------|------|-------------|-------------|
| id | UUID | PK, DEFAULT gen_random_uuid() | Primary key |
| code | VARCHAR(50) | UNIQUE, NOT NULL | Machine code (SUPER_ADMIN, ADMIN, etc.) |
| name | VARCHAR(100) | NOT NULL | Display name |
| description | TEXT | | Role description |
| is_system | BOOLEAN | DEFAULT false | Protected from deletion |
| created_at | TIMESTAMPTZ | DEFAULT now() | Audit |
| updated_at | TIMESTAMPTZ | DEFAULT now() | Audit |

#### permissions
| Column | Type | Constraints | Description |
|--------|------|-------------|-------------|
| id | UUID | PK, DEFAULT gen_random_uuid() | Primary key |
| code | VARCHAR(100) | UNIQUE, NOT NULL | Machine code (EMPLOYEE_CREATE, PAYROLL_APPROVE) |
| name | VARCHAR(150) | NOT NULL | Display name |
| module | VARCHAR(50) | NOT NULL | Module grouping |
| description | TEXT | | Permission description |
| created_at | TIMESTAMPTZ | DEFAULT now() | Audit |

#### user_roles
| Column | Type | Constraints | Description |
|--------|------|-------------|-------------|
| user_id | UUID | PK, FK -> users.id | User reference |
| role_id | UUID | PK, FK -> roles.id | Role reference |
| assigned_by | UUID | FK -> users.id | Who assigned |
| assigned_at | TIMESTAMPTZ | DEFAULT now() | When assigned |
| expires_at | TIMESTAMPTZ | | Optional expiry |

#### role_permissions
| Column | Type | Constraints | Description |
|--------|------|-------------|-------------|
| role_id | UUID | PK, FK -> roles.id | Role reference |
| permission_id | UUID | PK, FK -> permissions.id | Permission reference |

---

*Document Version: 1.0*  
*Last Updated: 2024*  
*Status: DRAFT - Pending Review*
-NoNewline
