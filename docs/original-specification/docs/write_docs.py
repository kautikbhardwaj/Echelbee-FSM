import os

files_content = {
    'API_DESIGN.md': '''# Ech El Bee Field Management System - API Design

## 1. Overview

This document defines the RESTful API specification for the Ech El Bee FMS backend. The API follows OpenAPI 3.0 specification, uses JSON for request/response bodies, and implements standard HTTP status codes.

**Base URL**: `https://api.echelbee.com/v1` (production) / `http://localhost:3000/v1` (development)

**Authentication**: Bearer token (JWT) in Authorization header

**Content-Type**: `application/json` (except file uploads: `multipart/form-data`)

## 2. Global Conventions

### 2.1 HTTP Status Codes

| Code | Meaning |
|------|---------|
| 200 | Success (GET, PUT, PATCH) |
| 201 | Created (POST) |
| 204 | No Content (DELETE) |
| 400 | Bad Request - Validation error |
| 401 | Unauthorized - Invalid/expired token |
| 403 | Forbidden - Insufficient permissions |
| 404 | Not Found |
| 409 | Conflict - Duplicate resource |
| 422 | Unprocessable Entity - Business rule violation |
| 429 | Too Many Requests - Rate limited |
| 500 | Internal Server Error |
| 503 | Service Unavailable |

### 2.2 Standard Response Format

**Success Response**:
```json
{
  "success": true,
  "data": {},
  "meta": {
    "timestamp": "2024-01-15T10:30:00Z",
    "requestId": "req_abc123"
  }
}
```

**Error Response**:
```json
{
  "success": false,
  "error": {
    "code": "VALIDATION_ERROR",
    "message": "Invalid input data",
    "details": [
      {"field": "email", "message": "Email is required"}
    ]
  },
  "meta": {
    "timestamp": "2024-01-15T10:30:00Z",
    "requestId": "req_abc123"
  }
}
```

**Paginated Response**:
```json
{
  "success": true,
  "data": [],
  "meta": {
    "timestamp": "2024-01-15T10:30:00Z",
    "requestId": "req_abc123",
    "pagination": {
      "page": 1,
      "limit": 20,
      "total": 150,
      "totalPages": 8,
      "hasNext": true,
      "hasPrev": false
    }
  }
}
```

### 2.3 Query Parameters

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| page | integer | 1 | Page number (1-based) |
| limit | integer | 20 | Items per page (max 100) |
| sortBy | string | created_at | Sort field |
| sortOrder | string | desc | asc / desc |
| search | string | | Global search term |
| filter[field] | string | | Field-specific filter |
| dateFrom | date | | Filter date range start |
| dateTo | date | | Filter date range end |

### 2.4 Rate Limiting

- Authenticated: 1000 requests/minute
- Auth endpoints: 10 requests/minute
- File upload: 50 requests/minute
- WebSocket: 50 connections/user

## 3. Authentication Module

### 3.1 POST /auth/login

**Request**:
```json
{
  "email": "user@company.com",
  "password": "securePassword123",
  "deviceId": "device_abc123",
  "deviceName": "Samsung Galaxy S24",
  "platform": "ANDROID",
  "fcmToken": "fcm_token_xyz"
}
```

**Response (200)**:
```json
{
  "success": true,
  "data": {
    "user": {
      "id": "uuid",
      "email": "user@company.com",
      "fullName": "John Doe",
      "roles": ["EMPLOYEE"],
      "permissions": ["ATTENDANCE_SELF", "LEAVE_SELF"]
    },
    "accessToken": "eyJhbGciOiJIUzI1NiIs...",
    "refreshToken": "eyJhbGciOiJIUzI1NiIs...",
    "expiresIn": 900
  }
}
```

### 3.2 POST /auth/refresh

**Request**:
```json
{
  "refreshToken": "eyJhbGciOiJIUzI1NiIs..."
}
```

**Response (200)**: New access + refresh token pair (rotation)

### 3.3 POST /auth/logout

**Request**:
```json
{
  "refreshToken": "eyJhbGciOiJIUzI1NiIs...",
  "revokeAllDevices": false
}
```

**Response (204)**: No content

### 3.4 POST /auth/forgot-password

**Request**:
```json
{
  "email": "user@company.com"
}
```

**Response (200)**: Success (always returns success for security)

### 3.5 POST /auth/reset-password

**Request**:
```json
{
  "token": "reset_token_from_email",
  "password": "newSecurePassword123",
  "confirmPassword": "newSecurePassword123"
}
```

**Response (200)**: Success

### 3.6 POST /auth/change-password

**Request** (Authenticated):
```json
{
  "currentPassword": "oldPassword",
  "newPassword": "newSecurePassword123",
  "confirmPassword": "newSecurePassword123"
}
```

### 3.7 GET /auth/me

**Response (200)**: Current user profile with roles, permissions, employee link

### 3.8 GET /auth/sessions

**Response (200)**: Active device sessions for current user

### 3.9 DELETE /auth/sessions/:sessionId

Revoke specific session

---

*Document Version: 1.0*  
*Last Updated: 2024*  
*Status: DRAFT - Pending Review*'''
}

for filename, content in files_content.items():
    filepath = f'D:/FSM/docs/{filename}'
    with open(filepath, 'w', encoding='utf-8') as f:
        f.write(content)
    print(f'Written {filename} ({len(content)} chars)')

print('All files written successfully!')
