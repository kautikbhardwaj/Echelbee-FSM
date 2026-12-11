# MASTER PROJECT DEVELOPMENT PROMPT
# ECH EL BEE PIXEL 2 PAPER – ENTERPRISE FIELD MANAGEMENT & HRMS PLATFORM

## 1. PROJECT OVERVIEW

**Company Name:** Ech El Bee Pixel 2 Paper

**Official Website:** https://www.echelbee.in

**Project Name:** Ech El Bee Field Management System

**Application Type:** Enterprise Field Service Management + Employee Management + Attendance + Leave Management + Payroll System.

### Project Objective

Develop a complete, production-ready, enterprise-grade Field Management Application for Ech El Bee Pixel 2 Paper.

The application must provide centralized control over field employees, service calls, customer management, GPS tracking, attendance, leave management, employee salary structures, payroll calculations, and salary slip generation.

The application must have two primary interfaces:

1. **Admin Web Portal:** For management, administrators, HR, payroll operations, employee monitoring, service call allocation, and reporting.
2. **Employee Mobile Application:** For employees to receive service calls, manage assignments, mark attendance, apply for leave, share location, submit service reports, and view their salary slips.

The system must have a centralized backend and database. Every activity performed through the mobile application must synchronize with the admin portal.

The application must be modular, scalable, secure, responsive, and suitable for real-world business operations.

IMPORTANT: Do not create just a UI prototype or a static dashboard. Develop a fully functional application with real authentication, database operations, API integrations, calculations, notifications, and working business logic.

---

# 2. BUSINESS WEBSITE AND BRANDING

Before development, review:

https://www.echelbee.in

Understand the company's business, services, branding, products, and industry.

Use the company's website as a reference for:

- Company identity
- Logo
- Brand colours
- Business information
- Company description
- Contact information
- Branding of the admin portal
- Branding of the employee application
- Salary slip design

The application should use professional corporate branding.

The company name should appear as:

**Ech El Bee Pixel 2 Paper**

Use the official logo wherever appropriate.

---

# 3. APPLICATION ARCHITECTURE

Develop the application with the following components:

### A. Admin Web Portal

A responsive web-based administration portal accessible through desktop, laptop, tablet, and mobile browsers.

### B. Employee Mobile Application

Develop an Android and iOS-compatible mobile application.

The application should support:

- Secure login
- Employee registration
- Background GPS tracking during applicable company-defined working periods
- Push notifications
- Attendance
- Leave applications
- Service call management
- Customer information
- Document and image uploads
- Salary slip viewing
- Offline functionality

### C. Central Backend

Develop centralized backend services responsible for:

- Authentication
- Employee management
- Service call management
- GPS tracking
- Attendance processing
- Leave calculations
- Payroll calculations
- Email notifications
- Push notifications
- Reports
- Audit logging

### D. Central Database

Use a relational database to store all employee, customer, attendance, service call, payroll, location, and system information.

Every module must be interconnected.

---

# 4. USER ROLES AND ACCESS CONTROL

The system should support the following roles:

1. Super Admin
2. Admin
3. HR / Payroll Administrator
4. Field Employee

### Super Admin

Full access to all application features.

### Admin

Access to employee management, service calls, GPS tracking, attendance, reports, and operational settings.

### HR / Payroll Administrator

Access to employee information, leave management, attendance records, salary structures, payroll processing, and salary slips.

### Field Employee

Access only to personal information, assigned service calls, attendance, leave applications, GPS-related settings, notifications, and personal salary slips.

Implement Role-Based Access Control (RBAC).

Every module and action must respect user permissions.

---

# 5. ADMIN LOGIN AND AUTHENTICATION

Create a dedicated Admin Login Portal.

The following login identities must redirect to the same Admin Dashboard:

- Admin
- Pramod Sharma
- Pramod

These should be aliases for the same authorized administrator account, not separate administrator accounts.

### Initial Admin Credentials

Username: Admin

Initial Password: Echelbee@2026

The initial password should be used only for first-time deployment and securely stored as a password hash.

Do not hardcode credentials in frontend source code or expose them in API responses.

Require a password change on first login.

### Forgot Password / Reset Password

Display a prominent Reset Password button on the Admin Login page.

When clicked:

1. Generate a secure password reset request.
2. Send a reset notification to Support@echelbee.in.
3. Include the administrator account identity and request timestamp.
4. Allow an authorized support administrator to initiate a secure password recovery process.
5. Generate a single-use, expiring password reset link.
6. Record the reset activity in the audit log.

All support-related emails throughout the application must be sent to:

Support@echelbee.in

Use SMTP or a transactional email provider.

Never expose reset tokens or passwords in application logs.

---

# 6. EMPLOYEE REGISTRATION AND ACCOUNT MANAGEMENT

Employees will install the mobile application and register their own accounts.

### Registration Form

Mandatory fields:

- Full Name
- Employee ID
- Personal Email Address
- Mobile Number
- Department
- Designation
- Password
- Confirm Password
- Profile Photograph

Optional fields:

- Emergency Contact
- Address
- Date of Birth
- Date of Joining
- Bank Information

### Employee Registration Workflow

1. Employee installs the application.
2. Employee completes registration.
3. Email verification is performed.
4. Account is submitted for administrator approval.
5. Employee profile appears in the Admin Portal.
6. Admin verifies the employee.
7. Admin activates the account.
8. Admin configures employee salary structure.
9. Employee becomes eligible for service assignments and payroll.

Employee account registration and payroll activation must be separate processes.

### Forgot Password

Employees should be able to reset passwords through their registered personal email addresses.

Workflow:

1. Employee selects Forgot Password.
2. Enters registered email.
3. System sends a password reset link.
4. Employee opens the link.
5. Employee creates a new password.

Password reset links must expire after 15 minutes and be usable only once.

---

# 7. ADMIN DASHBOARD

Create a modern, interactive administration dashboard.

### Dashboard Statistics

Display:

- Total Registered Employees
- Active Employees
- Inactive Employees
- Pending Employee Approvals
- Employees Currently Online
- Employees Currently Offline
- Employees with Location Disabled
- Total Customers
- Total Service Calls
- Today's Service Calls
- Assigned Service Calls
- Pending Service Calls
- Completed Service Calls
- Overdue Service Calls
- Employees on Leave
- Employees Absent Today
- Employees Present Today
- Monthly Attendance Summary
- Monthly Payroll Summary

### Dashboard Widgets

Include:

- Employee Location Map
- Recent Employee Activities
- Recent Service Calls
- Service Call Completion Chart
- Attendance Overview
- Leave Overview
- Employee Performance
- Monthly Payroll Overview
- Location Alerts
- System Notifications

Allow dashboard customization through admin settings.

---

# 8. EMPLOYEE MANAGEMENT

Create a comprehensive employee management section.

Display every employee who has registered through the mobile application.

### Employee Profile

Each employee should have an individual profile containing:

- Employee Photograph
- Employee ID
- Full Name
- Email
- Mobile Number
- Department
- Designation
- Date of Joining
- Employment Status
- Account Status
- Current GPS Status
- Last Known Location
- Last Active Time
- Device Model
- Operating System
- Application Version
- Attendance Summary
- Leave Balance
- Assigned Service Calls
- Completed Service Calls
- Salary Information
- Payroll History

### Admin Actions

Admin should be able to:

- Add Employee
- Edit Employee
- Approve Registration
- Reject Registration
- Activate Account
- Deactivate Account
- Suspend Account
- Reset Password
- Assign Department
- Change Designation
- Configure Salary
- View Attendance
- View Leave History
- View Location History
- View Service Call History
- Export Employee Details

All sensitive changes must be audit logged.

---

# 9. SERVICE CALL MANAGEMENT

Create a complete service call allocation and management system.

### Service Call Creation

Admin should be able to create service calls with:

- Service Call ID
- Customer Name
- Customer Company
- Contact Person
- Contact Number
- Email Address
- Customer Address
- GPS Coordinates
- Machine / Equipment Details
- Machine Serial Number
- Installation Date
- Warranty Status
- Complaint Description
- Complaint Category
- Priority
- Expected Completion Date
- Assigned Employee
- Supporting Images
- Supporting Documents
- Admin Remarks

### Service Call Status

Support the following statuses:

1. New
2. Assigned
3. Accepted
4. Travelling
5. Reached Customer Location
6. Work in Progress
7. Pending Parts
8. Pending Customer Approval
9. Completed
10. Admin Verified
11. Closed
12. Cancelled

### Assignment Workflow

Admin creates a service call.

↓

Admin selects the employee.

↓

Employee receives a push notification.

↓

Employee accepts the assignment.

↓

Employee starts travelling.

↓

Employee reaches customer location.

↓

Employee starts the service activity.

↓

Employee uploads photographs and service details.

↓

Employee submits the completion report.

↓

Admin verifies the report.

↓

Service call is closed.

### Service Call Restrictions

- Only authorized users can assign calls.
- Employees must not access another employee's assignments unless explicitly authorized.
- Completed calls must not be edited without authorization.
- All status changes must be recorded.
- Admin should be able to reassign calls.
- Overdue calls should trigger notifications.

---

# 10. EMPLOYEE MOBILE APPLICATION

Develop a professional mobile application with an intuitive interface.

### Employee Home Screen

Display:

- Welcome Message
- Employee Name
- Employee ID
- Today's Date
- Attendance Status
- Location Tracking Status
- Today's Assigned Jobs
- Upcoming Service Calls
- Completed Service Calls
- Leave Balance
- Notifications
- Recent Activities

### Mobile Application Menu

Include:

1. Dashboard
2. My Profile
3. My Service Calls
4. Attendance
5. Apply Leave
6. Leave History
7. Location Status
8. Salary Slips
9. Notifications
10. Help & Support
11. Settings
12. Logout

### Service Call Screen

Employees should be able to:

- View assigned service calls.
- View customer details.
- Call customers.
- Navigate to customer locations.
- Accept or reject assignments with a reason.
- Start travelling.
- Mark arrival.
- Start work.
- Upload photographs.
- Upload videos.
- Add remarks.
- Capture customer signatures.
- Submit service completion reports.

Mandatory fields must be completed before submitting a service call as completed.

---

# 11. GPS LOCATION TRACKING SYSTEM

This is one of the most important components of the application.

Develop a reliable employee location tracking system.

### Location Tracking Frequency

Default tracking interval:

**Every 10 minutes.**

The mobile application should collect and synchronize employee location information with the central database at the configured interval.

The tracking interval must be configurable by Admin.

### Information to Capture

- Employee ID
- Latitude
- Longitude
- GPS Accuracy
- Timestamp
- Device Model
- Battery Percentage
- Network Status
- Location Services Status
- Movement Status
- Speed, where available

### Admin Location Dashboard

Admin should be able to:

- View employee locations on a live map.
- View all active employees.
- View last known employee locations.
- View location history.
- View daily travel routes.
- Replay employee movement history.
- View distance travelled.
- View time spent at customer locations.
- View employees with disabled GPS.
- Filter employees by department.
- Filter employees by location status.

### GPS Tracking Policy

Tracking should follow the company's declared employee tracking policy.

The application must:

- Request appropriate location permissions.
- Explain why background location access is required.
- Provide transparent tracking indicators.
- Track during company-authorized periods.
- Handle Android and iOS background execution restrictions.
- Queue location records when offline.
- Synchronize queued records when internet connectivity returns.
- Store the last successful location timestamp.

Do not falsely report a device as live when the operating system has suspended location updates.

---

# 12. LOCATION DISABLED ALERT SYSTEM

Develop an automatic location monitoring and notification mechanism.

If an employee disables the device's location services, the application should detect this at the earliest possible opportunity.

### Notification Workflow

First detection:

Send Push Notification 1.

Message:

"Your device location is currently turned OFF. Please enable location services immediately as per company policy."

If location remains disabled:

Send Push Notification 2.

Message:

"Reminder: Your location services are still disabled. Please enable them immediately."

If location remains disabled:

Send Push Notification 3.

Message:

"Final Reminder: Please enable your device location services immediately."

### Maximum Notifications

Maximum three notifications for the same continuous incident.

If location remains disabled after three notifications:

Automatically send an email to:

Support@echelbee.in

### Email Subject

Employee Location Disabled Alert

### Email Information

- Employee Name
- Employee ID
- Registered Email
- Mobile Number
- Last Known Location
- Last Successful GPS Timestamp
- Time Location Was Last Confirmed Enabled
- Device Model
- Operating System
- Duration of Location Interruption
- Number of Notifications Sent

Do not send repeated emails for the same continuous incident.

After location is restored, close the incident. A subsequent disabling event should create a new incident.

Maintain a complete location alert history in the Admin Portal.

IMPORTANT: Mobile operating systems may not immediately expose location-setting changes to a background application. Implement the strongest supported detection method, and clearly distinguish confirmed GPS-disabled events from missed location updates, permission revocation, network failure, and application termination.

---

# 13. ATTENDANCE MANAGEMENT

Create a complete attendance management system integrated with GPS tracking and payroll.

### Company Working Week

Monday to Saturday.

Sunday is a weekly off.

### Standard Office Timing

Office Start Time: 9:30 AM

Office End Time: 5:45 PM

The attendance system must use these timings as its default policy.

Admin should be able to configure future changes.

### Attendance Information

Capture:

- Employee ID
- Employee Name
- Date
- Check-In Time
- Check-Out Time
- Total Working Hours
- Check-In GPS Location
- Check-Out GPS Location
- Device Information
- Attendance Status
- Remarks

### Attendance Status

- Present
- Absent
- Half Day
- Late
- Early Exit
- Paid Leave
- Sick Leave
- Casual Leave
- Leave Without Pay
- Holiday
- Weekly Off
- Official Duty
- Work From Field

### Attendance Rules

- Attendance must be recorded through the employee application.
- Check-in and check-out should capture location.
- Attendance records must be synchronized with the backend.
- Employees should not be able to modify approved attendance records.
- Admin can correct attendance with mandatory remarks.
- All attendance changes must be audit logged.

---

# 14. SPECIAL SATURDAY ATTENDANCE POLICY

Saturday is a special working day and is dependent on service call requirements.

However, attendance is mandatory.

### Saturday Working Policy

If an employee checks out after 2:30 PM, the system must automatically count the attendance as a full working day.

Examples:

| Check-Out Time | Attendance |
|---|---|
| 2:15 PM | Admin-configurable short attendance rule |
| 2:30 PM | Admin-configurable short attendance rule |
| 2:31 PM | Full Day |
| 3:00 PM | Full Day |
| 4:00 PM | Full Day |
| 5:00 PM | Full Day |

The exact boundary rule must be configurable. The default full-day condition should be strictly later than 2:30 PM.

If the employee checks out before the specified time, Admin should be able to configure whether the attendance is treated as:

- Half Day
- Short Attendance
- Leave Deduction
- Approved Exception

The Saturday policy must be independent of normal Monday-to-Friday attendance rules.

---

# 15. LEAVE MANAGEMENT SYSTEM

Develop a comprehensive leave management module.

The company currently provides two primary leave categories:

1. Casual Leave (CL)
2. Sick Leave (SL)

The leave management system must automatically calculate employee leave balances.

## 15.1 Casual Leave (CL)

Annual Allocation:

**13 Days Per Year**

Casual Leave must be credited monthly rather than credited entirely at the beginning of the year.

### Monthly Accrual Calculation

13 ÷ 12 = 1.083333 days per month.

The system should internally maintain sufficient decimal precision and display the balance to two decimal places.

### Casual Leave Rules

- Credit 1.083333 days every month.
- Credit should occur automatically.
- Unused leave must carry forward to the following month.
- Unused leave must carry forward to the next year.
- No automatic year-end reset.
- Leave balance must remain available until utilized, subject to future admin-configured policy changes.
- Admin must be able to manually correct leave balances with a recorded reason.

### Example

| Month | Opening Balance | Monthly Credit | Leave Used | Closing Balance |
|---|---:|---:|---:|---:|
| January | 0.00 | 1.08 | 0.00 | 1.08 |
| February | 1.08 | 1.08 | 0.50 | 1.66 |
| March | 1.66 | 1.08 | 0.00 | 2.74 |
| April | 2.74 | 1.08 | 1.00 | 2.82 |

The actual calculation must use full precision rather than rounded displayed figures.

### Carry Forward

Unused Casual Leave must carry forward:

- Month to month.
- Year to year.

There should be no automatic expiry under the initial policy.

---

## 15.2 Sick Leave (SL)

Annual Allocation:

**7 Days Per Year**

The system should automatically maintain the employee's annual sick leave entitlement.

Admin should be able to configure:

- Annual Sick Leave Allocation
- Credit Frequency
- Carry Forward Rules
- Maximum Accumulation
- Encashment Rules
- Expiry Rules

Initial allocation: 7 days annually.

Do not assume that sick leave has the same carry-forward rules as casual leave.

---

# 16. LEAVE APPLICATION AND APPROVAL WORKFLOW

Employees should be able to apply for leave through the mobile application.

### Leave Application Form

Fields:

- Employee Name
- Employee ID
- Leave Type
- Start Date
- End Date
- Total Leave Days
- Reason
- Supporting Document
- Application Date

### Workflow

Employee applies for leave.

↓

Admin receives notification.

↓

Admin reviews available leave balance.

↓

Admin approves or rejects.

↓

Employee receives notification.

↓

Approved leave updates attendance.

↓

Payroll automatically considers the leave status.

### Leave Management Dashboard

Admin should be able to see:

- Total Employees on Leave
- Pending Leave Requests
- Approved Leave Requests
- Rejected Leave Requests
- Employee-wise Leave Balance
- Casual Leave Balance
- Sick Leave Balance
- Monthly Leave Summary
- Annual Leave Summary

Admin must be able to approve, reject, cancel, or modify leave requests with proper audit logging.

---

# 17. PUBLIC HOLIDAY MANAGEMENT

Create a dedicated Holiday Management module.

Admin must update the company's holiday calendar every year.

### Admin Features

- Add Holiday
- Edit Holiday
- Delete Holiday
- Import Holidays from Excel
- Export Holiday List
- Publish Holiday Calendar
- Configure Applicable Branches
- Configure Applicable Departments

### Holiday Information

- Holiday Name
- Holiday Date
- Description
- Applicable Location
- Holiday Category
- Optional / Mandatory Status

The application should automatically consider published holidays while calculating attendance and payroll.

Historical holiday records must never be changed automatically when a new year's calendar is published.

---

# 18. SALARY STRUCTURE MANAGEMENT

Develop a comprehensive employee salary configuration module in the Admin Portal.

Every employee may have a different CTC and salary breakup.

Therefore, salary structures must be configured individually.

### New Employee Salary Configuration

When a new employee registers:

1. Admin opens the employee profile.
2. Admin selects Salary Configuration.
3. Admin enters the employee's annual CTC.
4. Admin configures individual salary components.
5. Admin saves the salary structure.
6. The system validates the salary breakup.
7. The employee becomes eligible for payroll processing.

An employee must not automatically receive another employee's salary structure.

### Employee Salary Fields

- Annual CTC
- Monthly CTC
- Monthly Gross Salary
- Effective Date
- Salary Revision Date
- Salary Structure Status
- Payroll Activation Status

Maintain salary revision history.

Previous payroll records must not be recalculated automatically when a new salary structure is introduced.

---

# 19. DEFAULT SALARY BREAKUP

Use the following components as the initial default salary template.

All values must remain editable individually for every employee.

### Salary Components

| Salary Component | Default Value |
|---|---:|
| Basic Salary | 25.97% |
| House Rent Allowance | 16.29% |
| Special Allowance | 29.86% |
| Uniform Allowance | ₹1,000 Fixed |
| Medical Allowance | ₹1,000 Fixed |
| Conveyance Allowance | 7.28% |
| Communication Allowance | ₹1,000 Fixed |
| Value Added Recognition | 15.62% |

### Important Salary Configuration Requirements

Admin should be able to configure every component as:

- Fixed Monthly Amount
- Fixed Annual Amount
- Percentage of Annual CTC
- Percentage of Monthly CTC
- Percentage of Basic Salary
- Percentage of another configurable salary component

Each salary component should have:

- Component Name
- Component Type
- Calculation Basis
- Percentage / Fixed Amount
- Monthly or Annual Frequency
- Taxable / Non-Taxable Classification
- Effective Date
- Active / Inactive Status

### Salary Validation

The provided percentages total 95.02%, before adding the three fixed ₹1,000 allowances.

Therefore, do not blindly assume that all percentages plus fixed amounts automatically equal the employee's CTC.

The application must:

- Allow Admin to select the calculation basis.
- Calculate all components accurately.
- Display the total salary breakup.
- Display any unallocated amount.
- Display any amount exceeding the configured CTC.
- Warn Admin about salary structure mismatches.
- Require correction or authorized confirmation before activation.

The salary structure must be validated before payroll processing.

---

# 20. PAYROLL MANAGEMENT SYSTEM

Develop an automated payroll engine.

The payroll engine must fetch information from:

- Employee Management
- Salary Structure
- Attendance Management
- Leave Management
- Holiday Management
- Manual Salary Adjustments

### Payroll Workflow

Admin logs into the portal.

↓

Opens Payroll Management.

↓

Selects Payroll Month.

↓

Selects Employee.

↓

System automatically retrieves employee salary structure.

↓

System retrieves attendance records.

↓

System retrieves approved leave records.

↓

System calculates payable days.

↓

System calculates salary earnings.

↓

System calculates deductions.

↓

System displays net salary.

↓

Admin reviews calculations.

↓

Admin approves payroll.

↓

System generates PDF Salary Slip.

↓

Admin downloads or shares the salary slip.

### Payroll Summary

Display:

- Employee Name
- Employee ID
- Annual CTC
- Monthly Salary
- Total Calendar Days
- Total Working Days
- Weekly Off Days
- Public Holidays
- Present Days
- Casual Leave
- Sick Leave
- Other Paid Leave
- Leave Without Pay
- Payable Days
- Gross Earnings
- Total Deductions
- Net Salary Payable

---

# 21. ATTENDANCE-BASED SALARY CALCULATION

The salary calculation must be linked with attendance and approved leave.

The payroll engine must distinguish between:

- Present Days
- Paid Casual Leave
- Paid Sick Leave
- Other Paid Leave
- Public Holidays
- Weekly Offs
- Leave Without Pay
- Unauthorized Absence
- Half Days
- Approved Official Duty

### Leave Deduction

If an employee has sufficient paid leave balance, approved leave should be treated according to the relevant paid leave policy.

If the employee has exhausted the available paid leave balance, additional eligible leave days should be classified as Leave Without Pay (LWP), subject to the configured policy.

### Salary Deduction Formula

Use a configurable payroll divisor.

For example:

Daily Salary = Monthly Payable Salary ÷ Configured Payroll Divisor

LWP Deduction = Daily Salary × LWP Days

The payroll divisor should be configurable as:

- Calendar Days in Month
- Fixed 30 Days
- Actual Working Days

Admin must select the applicable company payroll policy.

Do not automatically deduct salary for Sundays, public holidays, or weekly offs without considering the applicable attendance and leave rules.

### Half-Day Calculation

Admin should be able to configure how half-day attendance affects salary.

All calculations must be transparent and visible in the salary calculator.

---

# 22. MANUAL SALARY ADJUSTMENTS

Admin must have the option to add manual deductions or earnings for individual employees for a particular payroll month.

### Manual Earnings

- Performance Incentive
- Bonus
- Fuel Reimbursement
- Mobile Reimbursement
- Travel Reimbursement
- Special Allowance
- Other Earnings

### Manual Deductions

- Salary Advance Recovery
- Loan Recovery
- Penalty
- Other Deduction
- Attendance Adjustment
- Other Authorized Recovery

### Adjustment Form

Fields:

- Employee Name
- Employee ID
- Payroll Month
- Adjustment Type
- Amount
- Reason
- Remarks
- Added By
- Date and Time

All manual adjustments must be recorded in an immutable audit log.

Admin should be able to edit or reverse adjustments before payroll is finalized, subject to permissions.

---

# 23. ADDITIONAL STATUTORY PAYROLL COMPONENTS

Keep the payroll engine ready for India-specific payroll components.

Provide configurable fields for:

- Employee Provident Fund (EPF)
- Employer Provident Fund
- Employee State Insurance (ESI)
- Professional Tax
- Tax Deducted at Source (TDS)
- Other Statutory Deductions

These components must be configurable and should not be applied automatically unless enabled and appropriately configured.

Support applicable salary ceilings, exemptions, contribution rules, and effective dates through configuration.

Provide a compliance configuration area for authorized payroll administrators.

Do not hardcode tax or statutory rates. Ensure the company can update them as applicable rules change.

---

# 24. SALARY CALCULATOR – ADMIN PORTAL

Create a dedicated Salary Calculator section.

This should be one of the most important features of the Admin Portal.

### User Interface

Admin should see:

1. Employee Selection Dropdown
2. Payroll Month Selection
3. Employee Salary Structure
4. Attendance Summary
5. Leave Summary
6. Earnings Breakdown
7. Deductions Breakdown
8. Net Salary Calculation

### Automatic Calculation

As soon as Admin selects an employee and month, the system should automatically fetch:

- Employee CTC
- Monthly Salary
- Basic Salary
- HRA
- Special Allowance
- Uniform Allowance
- Medical Allowance
- Conveyance Allowance
- Communication Allowance
- Value Added Recognition
- Attendance
- Paid Leaves
- Unpaid Leaves
- Holidays
- Weekly Offs
- Manual Adjustments

The system should calculate the salary automatically.

### Salary Preview

Display a clear salary calculation sheet.

| Description | Amount |
|---|---:|
| Basic Salary | Calculated |
| HRA | Calculated |
| Special Allowance | Calculated |
| Uniform Allowance | Calculated |
| Medical Allowance | Calculated |
| Conveyance Allowance | Calculated |
| Communication Allowance | Calculated |
| Value Added Recognition | Calculated |
| Total Gross Earnings | Calculated |
| LWP Deduction | Calculated |
| Other Deductions | Calculated |
| Other Earnings | Calculated |
| Net Salary | Calculated |

All amounts must be generated from the employee's configured salary structure and attendance data.

### Admin Controls

Admin should be able to:

- Preview Salary
- Recalculate Salary
- Add Manual Earnings
- Add Manual Deductions
- Add Remarks
- Approve Salary
- Lock Payroll
- Generate Salary Slip
- Download Salary Slip
- Share Salary Slip

After payroll approval, lock the payroll record.

Any subsequent modification must require authorized reopening and must be recorded in the audit log.

---

# 25. SALARY SLIP GENERATION – PDF

Create a professional PDF salary slip for every employee.

The salary slip should use Ech El Bee Pixel 2 Paper branding.

### Company Information

- Company Logo
- Company Name
- Registered Address
- Contact Information
- Payroll Period

### Employee Information

- Employee Name
- Employee ID
- Designation
- Department
- Date of Joining
- PAN Number (if configured)
- UAN Number (if configured)

Sensitive bank details should not be displayed unless specifically required and authorized.

### Attendance Information

- Total Calendar Days
- Working Days
- Weekly Offs
- Public Holidays
- Present Days
- Paid Leaves
- Unpaid Leaves
- Payable Days

### Earnings Table

| Component | Amount |
|---|---:|
| Basic Salary | Calculated |
| HRA | Calculated |
| Special Allowance | Calculated |
| Uniform Allowance | Calculated |
| Medical Allowance | Calculated |
| Conveyance Allowance | Calculated |
| Communication Allowance | Calculated |
| Value Added Recognition | Calculated |
| Other Earnings | Calculated |
| Total Earnings | Calculated |

### Deductions Table

| Component | Amount |
|---|---:|
| LWP Deduction | Calculated |
| EPF | If applicable |
| ESI | If applicable |
| Professional Tax | If applicable |
| TDS | If applicable |
| Salary Advance | If applicable |
| Other Deductions | If applicable |
| Total Deductions | Calculated |

### Final Salary

Display prominently:

- Total Gross Earnings
- Total Deductions
- Net Salary Payable
- Net Salary in Words

### Footer

- Generated Date
- Generated By
- Company Name
- Authorized Signatory
- Digital Verification Reference

The PDF must be:

- Professionally formatted.
- Downloadable.
- Printable.
- Stored in employee payroll history.
- Available to authorized administrators.
- Shareable with employees through email.

### Employee Salary Slip Access

Employees should be able to view and download their own salary slips from the mobile application.

Employees must not be able to access another employee's salary information.

---

# 26. PAYROLL HISTORY AND REPORTING

Create a dedicated Payroll History module.

Display employee-wise monthly payroll records.

### Reports

- Monthly Payroll Summary
- Employee Salary Register
- Employee-wise Payroll History
- Attendance Deduction Report
- Leave Deduction Report
- Monthly Earnings Report
- Monthly Deduction Report
- Annual Payroll Report
- Salary Revision Report
- Manual Adjustment Report
- Department-wise Payroll Report

### Export Options

- PDF
- Excel
- CSV

Include filters for:

- Employee
- Department
- Month
- Year
- Payroll Status

---

# 27. EMPLOYEE ATTENDANCE AND LEAVE REPORTS

Admin should be able to generate:

- Daily Attendance Report
- Monthly Attendance Report
- Annual Attendance Report
- Employee-wise Attendance
- Late Arrival Report
- Early Exit Report
- Half-Day Report
- Absent Employee Report
- Leave Balance Report
- Leave Application Report
- Casual Leave Accrual Report
- Sick Leave Report
- LWP Report

Reports should be downloadable.

---

# 28. NOTIFICATION MANAGEMENT

Develop a centralized notification system.

### Employee Notifications

- New Service Call
- Service Call Reassignment
- Service Call Reminder
- Overdue Service Call
- Leave Approval
- Leave Rejection
- Attendance Reminder
- Location Disabled
- Payroll Notification
- Salary Slip Available
- Company Announcements

### Admin Notifications

- New Employee Registration
- Employee Account Approval
- Location Disabled Alert
- Attendance Exceptions
- Leave Application
- Service Call Completion
- Overdue Service Calls
- Failed GPS Synchronization
- Payroll Pending Approval
- Critical System Errors

Use push notifications for mobile devices and email for critical system events.

---

# 29. SUPPORT AND EMAIL MANAGEMENT

All support-related emails must be sent to:

Support@echelbee.in

Email events should include:

- Admin Password Reset Requests
- Employee Account Problems
- Location Disabled Alerts
- Application Errors
- Critical GPS Alerts
- System Failure Notifications
- Employee Support Requests

### Email Requirements

- Professional HTML email templates.
- Company branding.
- Appropriate subject lines.
- Timestamp.
- Employee identification where relevant.
- Error reference ID where applicable.

Use a secure email provider and maintain delivery logs.

---

# 30. CUSTOMER MANAGEMENT

Create a complete customer database.

### Customer Fields

- Customer Company Name
- Contact Person
- Mobile Number
- Email Address
- GST Number
- Customer Address
- City
- State
- PIN Code
- GPS Coordinates
- Installed Machine
- Machine Serial Number
- Installation Date
- Warranty Information
- AMC Information
- Previous Service History
- Customer Notes
- Supporting Documents

Admin should be able to add, edit, search, and export customers.

---

# 31. REPORTS AND ANALYTICS

Create an advanced analytics module.

### Service Analytics

- Total Service Calls
- Completed Calls
- Pending Calls
- Average Resolution Time
- Employee-wise Service Calls
- Customer-wise Complaints
- Repeat Complaints
- Monthly Service Trends

### Employee Analytics

- Attendance Percentage
- Leave Utilization
- Service Call Completion
- Average Response Time
- Travel Distance
- Working Hours
- Employee Activity

### GPS Analytics

- Daily Travel History
- Distance Travelled
- Customer Visit History
- Location Interruption History
- Location Disabled Incidents

### Payroll Analytics

- Monthly Payroll Cost
- Employee Salary Distribution
- Total Deductions
- Total LWP
- Department-wise Payroll

Use interactive charts, tables, date filters, and export functionality.

---

# 32. OFFLINE FUNCTIONALITY

The employee application must support limited offline operations.

When internet connectivity is unavailable:

- Previously downloaded service calls should remain accessible.
- Employees should be able to enter service remarks.
- Images should be queued for upload.
- Attendance events should be queued.
- GPS records should be stored locally.
- Leave applications should be saved as drafts.
- Service reports should be saved locally.

When connectivity returns:

- Automatically synchronize pending records.
- Avoid duplicate attendance records.
- Avoid duplicate service reports.
- Preserve original timestamps.
- Display synchronization status.

Use secure local storage.

---

# 33. ADMIN SETTINGS AND CONFIGURATION

Create a centralized Settings module.

Admin should be able to configure:

### Company Settings

- Company Name
- Logo
- Address
- Contact Information
- Support Email

### Attendance Settings

- Office Start Time
- Office End Time
- Weekly Working Days
- Sunday Off
- Saturday Policy
- Grace Period
- Late Mark Rules
- Half-Day Rules
- Attendance Correction Permissions

### Leave Settings

- Casual Leave Allocation
- Casual Leave Monthly Accrual
- Sick Leave Allocation
- Carry Forward Rules
- Leave Approval Workflow
- Leave Encashment
- Leave Expiry
- Financial / Calendar Year Settings

### GPS Settings

- Tracking Interval
- Location Permissions
- Accuracy Threshold
- Location Alert Rules
- Notification Limits
- Tracking Schedule

### Payroll Settings

- Salary Components
- Salary Percentages
- Fixed Allowances
- Calculation Basis
- Payroll Divisor
- Payroll Processing Date
- Salary Credit Date
- LWP Calculation
- Manual Adjustments
- Statutory Deductions

### Holiday Settings

- Annual Holiday Calendar
- Branch-wise Holidays
- State-wise Holidays

All settings must be changeable without modifying source code.

---

# 34. AUDIT LOGGING

Maintain an audit log of important system operations.

Record:

- Login Activity
- Failed Login Attempts
- Password Changes
- Employee Registration
- Employee Profile Changes
- Salary Structure Changes
- Attendance Modifications
- Leave Approvals
- Leave Rejections
- GPS Alerts
- Service Call Changes
- Payroll Calculations
- Manual Salary Adjustments
- Payroll Approvals
- Salary Slip Generation

Every record should include:

- User
- Action
- Previous Value
- New Value
- Timestamp
- IP Address, where available
- Device Information, where available

Audit logs should be accessible only to authorized administrators.

---

# 35. SECURITY REQUIREMENTS

Implement enterprise-level application security.

Requirements:

- HTTPS Everywhere
- Secure Password Hashing
- JWT Authentication
- Refresh Token Rotation
- Role-Based Access Control
- Multi-Factor Authentication Ready
- API Rate Limiting
- SQL Injection Prevention
- XSS Protection
- CSRF Protection
- Secure File Upload
- Encrypted Sensitive Information
- Session Expiry
- Secure Password Reset
- Device Session Management
- Audit Logs
- Database Backups
- Disaster Recovery

Employee salary information, personal information, and location records must have restricted access.

Ensure that employees can access only their own records.

---

# 36. DATABASE DESIGN

Use a properly normalized database.

Create separate tables for:

1. Users
2. Employees
3. Roles
4. Permissions
5. Employee Devices
6. Customers
7. Customer Machines
8. Service Calls
9. Service Call Assignments
10. Service Call Reports
11. Attendance
12. Attendance Corrections
13. Leave Types
14. Leave Transactions
15. Leave Applications
16. Holiday Calendar
17. Salary Structures
18. Salary Components
19. Salary Revisions
20. Payroll Records
21. Payroll Earnings
22. Payroll Deductions
23. Payroll Adjustments
24. Salary Slips
25. GPS Location History
26. Location Alerts
27. Notifications
28. Email Logs
29. Audit Logs
30. Application Settings

Use proper relationships, constraints, indexes, and database transactions.

Maintain historical records.

Never overwrite finalized payroll or historical attendance records without an authorized correction workflow.

---

# 37. RECOMMENDED TECHNOLOGY STACK

Use a modern, maintainable architecture.

### Mobile Application

Preferred: Flutter.

Alternative: React Native.

### Admin Portal

- React
- Next.js
- TypeScript
- Material UI or another professional component library

### Backend

Preferred: NestJS with Node.js and TypeScript.

Alternative: ASP.NET Core.

### Database

PostgreSQL.

### Cache and Background Jobs

Redis.

### Maps and GPS

Google Maps Platform.

### Notifications

Firebase Cloud Messaging.

### File Storage

AWS S3 or equivalent secure object storage.

### Authentication

JWT with refresh token rotation.

### Deployment

- Docker
- NGINX
- AWS or equivalent cloud hosting
- GitHub Actions CI/CD

Technology choices can be adjusted if the development platform has better-supported alternatives, but the architecture must remain modular and maintainable.

---

# 38. FUTURE-READY MODULES

Keep the architecture extensible for:

- Inventory Management
- Spare Parts Management
- Asset Management
- Expense Claims
- Travel Reimbursement
- Leave Encashment
- Overtime Management
- Employee Performance Management
- Customer Portal
- Vendor Portal
- QR Code Scanning
- Barcode Scanning
- Digital Signature
- WhatsApp Integration
- SMS Integration
- ERP Integration
- SAP Integration
- Tally Integration
- AI-Based Service Recommendations
- Predictive Maintenance
- Machine Service History
- Customer Feedback

These features should be architecturally supported without requiring a complete application rewrite.

---

# 39. USER INTERFACE AND DESIGN REQUIREMENTS

Develop a professional corporate UI.

### Admin Portal Design

- Modern enterprise dashboard.
- Responsive sidebar navigation.
- Professional data tables.
- Interactive graphs.
- Advanced search and filtering.
- Clear action buttons.
- Confirmation dialogs.
- Pagination.
- Dark and Light Modes.
- Notifications panel.
- Profile management.

### Mobile Application Design

- Clean dashboard.
- Easy navigation.
- Large touch-friendly buttons.
- Simple attendance screen.
- Easy service call management.
- Clear location status indicator.
- Easy leave application.
- Salary slip viewer.
- Offline synchronization indicator.

Prioritize usability and simplicity.

Avoid overcrowded interfaces.

The application should be easy to operate for employees who are not technically advanced.

---

# 40. DEVELOPMENT PHASES

Develop the application in the following phases.

### Phase 1 – Foundation

- Project Architecture
- Database
- Admin Authentication
- Employee Registration
- Employee Management
- RBAC
- Company Settings

### Phase 2 – Field Management

- Customer Management
- Service Call Creation
- Service Call Allocation
- Employee Mobile Application
- Service Call Completion
- Service Reports

### Phase 3 – GPS Tracking

- GPS Integration
- Background Location Tracking
- Location Synchronization
- Employee Location Map
- Location Disabled Detection
- Automated Alerts

### Phase 4 – Attendance and Leave

- Attendance Management
- Saturday Attendance Policy
- Monthly Casual Leave Accrual
- Sick Leave Management
- Carry Forward
- Leave Applications
- Holiday Management

### Phase 5 – Payroll

- Employee Salary Configuration
- Salary Component Management
- Salary Calculator
- Attendance-Based Payroll
- Leave-Based Deductions
- Manual Adjustments
- Payroll Approval
- PDF Salary Slip Generation

### Phase 6 – Analytics and Reporting

- Employee Reports
- Attendance Reports
- Leave Reports
- Payroll Reports
- Service Call Analytics
- GPS Analytics
- PDF and Excel Exports

### Phase 7 – Testing and Deployment

- Functional Testing
- Security Testing
- API Testing
- Mobile Device Testing
- GPS Background Testing
- Payroll Calculation Testing
- Database Backup Testing
- Production Deployment

---

# 41. MANDATORY BUSINESS LOGIC VALIDATION

Before final delivery, thoroughly test the following scenarios.

### Employee Registration

- New employee registers.
- Admin receives registration.
- Admin approves employee.
- Admin configures salary.
- Employee can access the mobile application.

### GPS Tracking

- Location is enabled.
- Location is disabled.
- Location permission is revoked.
- Internet connection is lost.
- Internet connection is restored.
- Device is restarted.
- Application is terminated.
- Background tracking resumes where supported.

### Attendance

- Employee checks in at 9:30 AM.
- Employee checks out at 5:45 PM.
- Employee checks out early.
- Employee attends on Saturday.
- Employee checks out at 2:31 PM on Saturday.
- Employee is absent.
- Employee is on approved leave.
- Employee attends on a public holiday.

### Casual Leave

- Employee receives 1.083333 days monthly.
- Employee uses part of the leave.
- Remaining leave carries forward.
- Remaining leave carries forward to the next year.
- Leave balance remains accurate after multiple transactions.

### Sick Leave

- Employee receives 7 annual sick leave days.
- Employee applies for sick leave.
- Admin approves or rejects.
- Leave balance updates correctly.

### Payroll

- Employee has full attendance.
- Employee takes paid casual leave.
- Employee takes paid sick leave.
- Employee exceeds available leave balance.
- Employee has unpaid leave.
- Admin adds a manual deduction.
- Admin adds a manual earning.
- Admin changes salary structure.
- Admin generates salary slip.
- Admin locks payroll.

Verify every calculation against independently calculated expected values.

---

# 42. FINAL DELIVERABLES

The completed solution must include:

1. Fully functional Admin Web Portal.
2. Fully functional Android Application.
3. iOS-compatible Mobile Application.
4. Complete Backend APIs.
5. PostgreSQL Database.
6. Database Schema and ER Diagram.
7. Authentication and Authorization.
8. Employee Management.
9. Service Call Management.
10. GPS Tracking System.
11. Location Disabled Alert System.
12. Attendance Management.
13. Leave Management.
14. Annual Holiday Management.
15. Employee Salary Configuration.
16. Automated Payroll Calculator.
17. Manual Salary Adjustment System.
18. PDF Salary Slip Generator.
19. Payroll History.
20. Analytics Dashboard.
21. Reporting System.
22. Email Integration.
23. Push Notification Integration.
24. Offline Synchronization.
25. Audit Logging.
26. Security Implementation.
27. API Documentation.
28. Deployment Configuration.
29. Database Backup Strategy.
30. Complete Source Code.
31. Testing Documentation.
32. User and Administrator Documentation.

---

# 43. FINAL DEVELOPMENT INSTRUCTIONS

Follow these instructions strictly:

1. Build a real working application, not a presentation or static prototype.
2. Implement actual backend and database connectivity.
3. Every dashboard button, form, menu, and action must work.
4. All calculations must be performed by validated backend business logic.
5. Do not use mock employee data or hardcoded dashboard statistics in production.
6. Do not hardcode employee salary structures.
7. Make all salary components configurable.
8. Preserve historical payroll and attendance data.
9. Ensure payroll calculations are accurate.
10. Ensure leave accrual and carry-forward calculations are accurate.
11. Ensure the Saturday attendance rule works exactly as specified.
12. Ensure location alerts are generated without duplicate notifications.
13. Ensure email notifications are delivered to the correct address.
14. Ensure employee data is securely isolated.
15. Ensure the admin portal and employee application use the same centralized database.
16. Provide proper error handling and meaningful messages.
17. Implement loading states, empty states, and confirmation dialogs.
18. Do not mark a feature as complete until it has been tested.
19. Do not leave critical features as TODOs or non-functional placeholders.
20. Maintain clean, modular, documented, and maintainable source code.

### IMPORTANT DEVELOPMENT APPROACH

Do not attempt to generate the entire application in one uncontrolled code-generation step.

First, prepare the complete architecture, database schema, module relationships, user workflows, and development roadmap.

Then develop the application module by module.

After completing each phase:

- Test all functionality.
- Validate database operations.
- Validate API responses.
- Validate business rules.
- Fix errors.
- Verify that previously developed modules continue to work.

Maintain a single source of truth for employee records, attendance, leaves, GPS records, salary structures, and payroll.

The final goal is to deliver a professional, reliable, secure, and production-ready Field Management and HRMS platform for **Ech El Bee Pixel 2 Paper**, which can be used for actual day-to-day company operations.