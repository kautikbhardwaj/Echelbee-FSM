# Ech El Bee Field Management System - Project Architecture

## 1. Executive Summary

This document defines the technical architecture for the **Ech El Bee Field Management System (FMS)** - a comprehensive enterprise platform for field service management and HR operations. The system comprises three primary applications sharing a centralized PostgreSQL database:

1. **Admin Portal** - Next.js/React/TypeScript web application for administrators
2. **Backend API** - NestJS/Node.js/TypeScript RESTful API server
3. **Employee Mobile App** - Flutter cross-platform mobile application (Android/iOS)

---

## 2. High-Level Architecture Diagram

```
(Architecture diagram - see full document)
```

---

## 3. Technology Stack

| Layer | Technology | Version | Justification |
|-------|------------|---------|---------------|
| **Admin Portal** | Next.js | 14+ | SSR, App Router, TypeScript support |
| | React | 18+ | Component-based, mature ecosystem |
| | TypeScript | 5+ | Type safety, maintainability |
| | Material UI | Latest | Professional UI components |
| **Backend** | NestJS | 10+ | Modular architecture, DI, TypeScript-first |
| | Node.js | 20+ LTS | Long-term support, performance |
| | Prisma ORM | 5+ | Type-safe database access, migrations |
| **Database** | PostgreSQL | 15+ | ACID, JSONB, advanced indexing |
| **Cache/Queue** | Redis | 7+ | Session storage, caching, BullMQ |
| **Mobile** | Flutter | 3.19+ | Single codebase Android/iOS |
| | Dart | 3.3+ | Null safety, modern features |
| **Auth** | JWT + Refresh Tokens | - | Stateless, scalable, rotation |
| **Maps/GPS** | Google Maps Platform | - | Geofencing, places, directions |
| **Push Notifications** | Firebase Cloud Messaging | - | Cross-platform, reliable |
| **File Storage** | AWS S3 / MinIO | - | Scalable, secure, signed URLs |
| **Email** | Nodemailer + SMTP | - | Flexible provider support |
| **Deployment** | Docker + Docker Compose | - | Containerization, consistency |
| | NGINX | - | Reverse proxy, SSL, rate limiting |
| | GitHub Actions | - | CI/CD pipelines |
