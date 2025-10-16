;; title: SchoolDAO Membership Contract
;; version: 1.0.0
;; summary: Manages parent and student enrollment in the school community
;; description: Handles registration, verification, and membership management for school governance

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u200))
(define-constant ERR_ALREADY_REGISTERED (err u201))
(define-constant ERR_NOT_REGISTERED (err u202))
(define-constant ERR_INVALID_DATA (err u203))
(define-constant ERR_STUDENT_NOT_FOUND (err u204))
(define-constant ERR_PARENT_NOT_FOUND (err u205))
(define-constant ERR_INSUFFICIENT_PERMISSIONS (err u206))
(define-constant ERR_ENROLLMENT_CLOSED (err u207))
(define-constant ERR_INVALID_GRADE (err u208))
(define-constant ERR_MAXIMUM_STUDENTS_REACHED (err u209))
(define-constant ERR_VERIFICATION_REQUIRED (err u210))

;; Member status constants
(define-constant MEMBER_STATUS_PENDING u1)
(define-constant MEMBER_STATUS_VERIFIED u2)
(define-constant MEMBER_STATUS_ACTIVE u3)
(define-constant MEMBER_STATUS_SUSPENDED u4)
(define-constant MEMBER_STATUS_INACTIVE u5)

;; Student status constants
(define-constant STUDENT_STATUS_ENROLLED u1)
(define-constant STUDENT_STATUS_ACTIVE u2)
(define-constant STUDENT_STATUS_GRADUATED u3)
(define-constant STUDENT_STATUS_TRANSFERRED u4)
(define-constant STUDENT_STATUS_WITHDRAWN u5)

;; Grade level constants
(define-constant MIN_GRADE u0)    ;; Kindergarten
(define-constant MAX_GRADE u12)   ;; 12th grade

;; Configuration constants
(define-constant MAX_STUDENTS_PER_PARENT u5)
(define-constant VERIFICATION_PERIOD u1008)  ;; 7 days in blocks

;; Data variables
(define-data-var next-parent-id uint u1)
(define-data-var next-student-id uint u1)
(define-data-var total-parents uint u0)
(define-data-var total-students uint u0)
(define-data-var enrollment-open bool true)
(define-data-var school-year (string-ascii 20) "2024-2025")

;; Parent/Guardian information
(define-map parents principal {
    parent-id: uint,
    name: (string-ascii 100),
    email: (string-ascii 100),
    phone: (string-ascii 20),
    address: (string-ascii 200),
    emergency-contact: (string-ascii 200),
    status: uint,
    verification-date: (optional uint),
    students-enrolled: uint,
    created-at: uint,
    last-updated: uint
})

;; Student information
(define-map students uint {
    student-name: (string-ascii 100),
    parent-guardian: principal,
    age: uint,
    grade-level: uint,
    special-needs: (string-ascii 200),
    medical-info: (string-ascii 200),
    emergency-contact: (string-ascii 200),
    status: uint,
    enrollment-date: uint,
    last-updated: uint
})

;; Parent-student relationships
(define-map parent-students { parent: principal, student-id: uint } bool)

;; Student lookup by parent
(define-map student-parent-lookup uint principal)

;; School staff and administrators
(define-map school-staff principal {
    name: (string-ascii 100),
    role: (string-ascii 50),
    permissions: uint,  ;; Bitmask for permissions
    active: bool,
    hired-date: uint
})

;; Verification requests
(define-map verification-requests principal {
    request-date: uint,
    documents-submitted: bool,
    reviewer: (optional principal),
    notes: (string-ascii 300),
    status: uint
})

;; Emergency contact information
(define-map emergency-contacts uint {
    student-id: uint,
    contact-name: (string-ascii 100),
    relationship: (string-ascii 50),
    phone: (string-ascii 20),
    authorized-pickup: bool
})

;; Initialize the contract
(begin
    ;; Set contract owner as first admin staff member
    (map-set school-staff CONTRACT_OWNER {
        name: "System Administrator",
        role: "Admin",
        permissions: u255,  ;; Full permissions
        active: true,
        hired-date: burn-block-height
    })
)

;; Public functions

;; Register as a parent/guardian
(define-public (register-parent
    (name (string-ascii 100))
    (email (string-ascii 100))
    (phone (string-ascii 20))
    (address (string-ascii 200)))
    (let ((parent-id (var-get next-parent-id)))
        ;; Validation
        (asserts! (is-none (map-get? parents tx-sender)) ERR_ALREADY_REGISTERED)
        (asserts! (>= (len name) u2) ERR_INVALID_DATA)
        (asserts! (>= (len email) u5) ERR_INVALID_DATA)
        (asserts! (>= (len phone) u10) ERR_INVALID_DATA)
        (asserts! (var-get enrollment-open) ERR_ENROLLMENT_CLOSED)
        
        ;; Create parent record
        (map-set parents tx-sender {
            parent-id: parent-id,
            name: name,
            email: email,
            phone: phone,
            address: address,
            emergency-contact: phone,  ;; Default to their phone
            status: MEMBER_STATUS_PENDING,
            verification-date: none,
            students-enrolled: u0,
            created-at: burn-block-height,
            last-updated: burn-block-height
        })
        
        ;; Create verification request
        (map-set verification-requests tx-sender {
            request-date: burn-block-height,
            documents-submitted: false,
            reviewer: none,
            notes: "Initial registration pending verification",
            status: MEMBER_STATUS_PENDING
        })
        
        (var-set next-parent-id (+ parent-id u1))
        (var-set total-parents (+ (var-get total-parents) u1))
        
        (print {action: "parent-registered", parent: tx-sender, parent-id: parent-id, name: name})
        (ok parent-id)
    )
)

;; Enroll a student
(define-public (enroll-student
    (student-name (string-ascii 100))
    (age uint)
    (grade-level uint)
    (special-needs (string-ascii 200))
    (medical-info (string-ascii 200))
    (emergency-contact (string-ascii 200)))
    (let ((parent-data (unwrap! (map-get? parents tx-sender) ERR_PARENT_NOT_FOUND))
          (student-id (var-get next-student-id)))
        
        ;; Validation
        (asserts! (is-eq (get status parent-data) MEMBER_STATUS_VERIFIED) ERR_VERIFICATION_REQUIRED)
        (asserts! (>= (len student-name) u2) ERR_INVALID_DATA)
        (asserts! (and (>= grade-level MIN_GRADE) (<= grade-level MAX_GRADE)) ERR_INVALID_GRADE)
        (asserts! (< (get students-enrolled parent-data) MAX_STUDENTS_PER_PARENT) ERR_MAXIMUM_STUDENTS_REACHED)
        (asserts! (var-get enrollment-open) ERR_ENROLLMENT_CLOSED)
        
        ;; Create student record
        (map-set students student-id {
            student-name: student-name,
            parent-guardian: tx-sender,
            age: age,
            grade-level: grade-level,
            special-needs: special-needs,
            medical-info: medical-info,
            emergency-contact: emergency-contact,
            status: STUDENT_STATUS_ENROLLED,
            enrollment-date: burn-block-height,
            last-updated: burn-block-height
        })
        
        ;; Link parent to student
        (map-set parent-students { parent: tx-sender, student-id: student-id } true)
        (map-set student-parent-lookup student-id tx-sender)
        
        ;; Update parent's student count
        (map-set parents tx-sender (merge parent-data {
            students-enrolled: (+ (get students-enrolled parent-data) u1),
            last-updated: burn-block-height
        }))
        
        (var-set next-student-id (+ student-id u1))
        (var-set total-students (+ (var-get total-students) u1))
        
        (print {action: "student-enrolled", student-id: student-id, parent: tx-sender, name: student-name})
        (ok student-id)
    )
)

;; Update parent information
(define-public (update-parent-info
    (email (string-ascii 100))
    (phone (string-ascii 20))
    (address (string-ascii 200))
    (emergency-contact (string-ascii 200)))
    (let ((parent-data (unwrap! (map-get? parents tx-sender) ERR_PARENT_NOT_FOUND)))
        ;; Validation
        (asserts! (>= (len email) u5) ERR_INVALID_DATA)
        (asserts! (>= (len phone) u10) ERR_INVALID_DATA)
        
        ;; Update parent information
        (map-set parents tx-sender (merge parent-data {
            email: email,
            phone: phone,
            address: address,
            emergency-contact: emergency-contact,
            last-updated: burn-block-height
        }))
        
        (print {action: "parent-info-updated", parent: tx-sender})
        (ok true)
    )
)

;; Update student information (by parent)
(define-public (update-student-info
    (student-id uint)
    (special-needs (string-ascii 200))
    (medical-info (string-ascii 200))
    (emergency-contact (string-ascii 200)))
    (let ((student-data (unwrap! (map-get? students student-id) ERR_STUDENT_NOT_FOUND)))
        ;; Check if caller is the parent/guardian
        (asserts! (is-eq tx-sender (get parent-guardian student-data)) ERR_UNAUTHORIZED)
        
        ;; Update student information
        (map-set students student-id (merge student-data {
            special-needs: special-needs,
            medical-info: medical-info,
            emergency-contact: emergency-contact,
            last-updated: burn-block-height
        }))
        
        (print {action: "student-info-updated", student-id: student-id, parent: tx-sender})
        (ok true)
    )
)

;; Staff/Admin functions

;; Verify a parent (staff only)
(define-public (verify-parent (parent principal) (notes (string-ascii 300)))
    (let ((parent-data (unwrap! (map-get? parents parent) ERR_PARENT_NOT_FOUND))
          (staff-data (unwrap! (map-get? school-staff tx-sender) ERR_UNAUTHORIZED)))
        
        ;; Check staff permissions
        (asserts! (get active staff-data) ERR_UNAUTHORIZED)
        (asserts! (> (get permissions staff-data) u0) ERR_INSUFFICIENT_PERMISSIONS)
        
        ;; Update parent status
        (map-set parents parent (merge parent-data {
            status: MEMBER_STATUS_VERIFIED,
            verification-date: (some burn-block-height),
            last-updated: burn-block-height
        }))
        
        ;; Update verification request
        (map-set verification-requests parent {
            request-date: (get created-at parent-data),
            documents-submitted: true,
            reviewer: (some tx-sender),
            notes: notes,
            status: MEMBER_STATUS_VERIFIED
        })
        
        (print {action: "parent-verified", parent: parent, verifier: tx-sender})
        (ok true)
    )
)

;; Add school staff member (admin only)
(define-public (add-staff-member
    (staff-member principal)
    (name (string-ascii 100))
    (role (string-ascii 50))
    (permissions uint))
    (let ((admin-data (unwrap! (map-get? school-staff tx-sender) ERR_UNAUTHORIZED)))
        ;; Check if caller is admin with full permissions
        (asserts! (is-eq (get permissions admin-data) u255) ERR_INSUFFICIENT_PERMISSIONS)
        (asserts! (get active admin-data) ERR_UNAUTHORIZED)
        
        ;; Add staff member
        (map-set school-staff staff-member {
            name: name,
            role: role,
            permissions: permissions,
            active: true,
            hired-date: burn-block-height
        })
        
        (print {action: "staff-added", staff: staff-member, role: role})
        (ok true)
    )
)

;; Suspend a parent (admin only)
(define-public (suspend-parent (parent principal) (reason (string-ascii 200)))
    (let ((parent-data (unwrap! (map-get? parents parent) ERR_PARENT_NOT_FOUND))
          (admin-data (unwrap! (map-get? school-staff tx-sender) ERR_UNAUTHORIZED)))
        
        ;; Check admin permissions
        (asserts! (>= (get permissions admin-data) u100) ERR_INSUFFICIENT_PERMISSIONS)
        (asserts! (get active admin-data) ERR_UNAUTHORIZED)
        
        ;; Suspend parent
        (map-set parents parent (merge parent-data {
            status: MEMBER_STATUS_SUSPENDED,
            last-updated: burn-block-height
        }))
        
        (print {action: "parent-suspended", parent: parent, reason: reason, admin: tx-sender})
        (ok true)
    )
)

;; Graduate a student (staff only)
(define-public (graduate-student (student-id uint))
    (let ((student-data (unwrap! (map-get? students student-id) ERR_STUDENT_NOT_FOUND))
          (staff-data (unwrap! (map-get? school-staff tx-sender) ERR_UNAUTHORIZED)))
        
        ;; Check staff permissions
        (asserts! (get active staff-data) ERR_UNAUTHORIZED)
        (asserts! (>= (get permissions staff-data) u10) ERR_INSUFFICIENT_PERMISSIONS)
        
        ;; Graduate student
        (map-set students student-id (merge student-data {
            status: STUDENT_STATUS_GRADUATED,
            last-updated: burn-block-height
        }))
        
        (print {action: "student-graduated", student-id: student-id, staff: tx-sender})
        (ok true)
    )
)

;; Toggle enrollment status (admin only)
(define-public (toggle-enrollment)
    (let ((admin-data (unwrap! (map-get? school-staff tx-sender) ERR_UNAUTHORIZED)))
        (asserts! (is-eq (get permissions admin-data) u255) ERR_INSUFFICIENT_PERMISSIONS)
        (asserts! (get active admin-data) ERR_UNAUTHORIZED)
        
        (var-set enrollment-open (not (var-get enrollment-open)))
        (print {action: "enrollment-toggled", open: (var-get enrollment-open), admin: tx-sender})
        (ok (var-get enrollment-open))
    )
)

;; Read-only functions

;; Get parent information
(define-read-only (get-parent (parent principal))
    (map-get? parents parent)
)

;; Get student information
(define-read-only (get-student (student-id uint))
    (map-get? students student-id)
)

;; Check if user is a verified parent
(define-read-only (is-verified-parent (user principal))
    (match (map-get? parents user)
        parent (is-eq (get status parent) MEMBER_STATUS_VERIFIED)
        false
    )
)

;; Check if user is staff
(define-read-only (is-staff (user principal))
    (match (map-get? school-staff user)
        staff (get active staff)
        false
    )
)

;; Get parent's students
(define-read-only (get-parent-students (parent principal))
    (match (map-get? parents parent)
        parent-data (ok (get students-enrolled parent-data))
        ERR_PARENT_NOT_FOUND
    )
)

;; Get student's parent
(define-read-only (get-student-parent (student-id uint))
    (map-get? student-parent-lookup student-id)
)

;; Get verification request status
(define-read-only (get-verification-status (parent principal))
    (map-get? verification-requests parent)
)

;; Get membership statistics
(define-read-only (get-membership-stats)
    {
        total-parents: (var-get total-parents),
        total-students: (var-get total-students),
        enrollment-open: (var-get enrollment-open),
        school-year: (var-get school-year),
        current-block: burn-block-height
    }
)

;; Get staff information
(define-read-only (get-staff-info (staff principal))
    (map-get? school-staff staff)
)

;; Check parent-student relationship
(define-read-only (is-parent-of-student (parent principal) (student-id uint))
    (default-to false (map-get? parent-students { parent: parent, student-id: student-id }))
)

;; Get students by grade level (utility function)
(define-read-only (get-enrollment-count-by-grade (grade uint))
    ;; This is a simplified version - in a real implementation,
    ;; you might want to maintain separate counters for each grade
    (if (and (>= grade MIN_GRADE) (<= grade MAX_GRADE))
        (ok u0)  ;; Placeholder - would need iteration to count
        ERR_INVALID_GRADE
    )
)

;; Administrative read-only functions

;; Get all pending verifications (staff only)
(define-read-only (get-pending-verifications-count)
    ;; Placeholder for counting pending verifications
    ;; In a full implementation, this would iterate through verification requests
    u0
)

;; Check if enrollment period is active
(define-read-only (is-enrollment-open)
    (var-get enrollment-open)
)

;; Get current school year
(define-read-only (get-school-year)
    (var-get school-year)
)
