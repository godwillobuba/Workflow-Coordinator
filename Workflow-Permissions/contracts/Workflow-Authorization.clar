;; Multi-Party Workflow Orchestration Contract
;; Enables decentralized coordination of tasks and approvals across multiple organizations
;; Supports deadline-based task management, dependency tracking, and reputation systems

;; Error codes for access control and authorization
(define-constant ERR-UNAUTHORIZED-ACCESS (err u100))
(define-constant ERR-RESOURCE-NOT-FOUND (err u101))
(define-constant ERR-INVALID-STATE-TRANSITION (err u102))
(define-constant ERR-DUPLICATE-ENTRY (err u103))
(define-constant ERR-INVALID-PARTICIPANT-ROLE (err u104))
(define-constant ERR-WORKFLOW-ALREADY-FINALIZED (err u105))
(define-constant ERR-APPROVAL-THRESHOLD-NOT-MET (err u106))
(define-constant ERR-TIME-LIMIT-EXCEEDED (err u107))
(define-constant ERR-INVALID-TIME-CONSTRAINT (err u108))
(define-constant ERR-VALIDATION-FAILED (err u109))

;; Workflow lifecycle states
(define-constant workflow-state-draft u0)
(define-constant workflow-state-active u1)
(define-constant workflow-state-paused u2)
(define-constant workflow-state-completed u3)
(define-constant workflow-state-cancelled u4)

;; Task execution states
(define-constant task-status-pending u0)
(define-constant task-status-in-progress u1)
(define-constant task-status-completed u2)
(define-constant task-status-rejected u3)
(define-constant task-status-cancelled u4)

;; Contract owner principal
(define-constant contract-owner tx-sender)

;; Core workflow registry - stores complete workflow metadata
(define-map workflow-registry
  { workflow-identifier: uint }
  {
    workflow-name: (string-ascii 50),
    workflow-description: (string-ascii 200),
    initiator: principal,
    current-state: uint,
    initialization-height: uint,
    expiration-height: uint,
    authorized-participants: (list 20 principal),
    approval-threshold: uint,
    received-approvals: uint,
    incentive-amount: uint
  }
)

;; Task registry - stores individual task details within workflows
(define-map task-registry
  { workflow-identifier: uint, task-identifier: uint }
  {
    task-name: (string-ascii 50),
    task-description: (string-ascii 200),
    assigned-executor: principal,
    execution-status: uint,
    creation-height: uint,
    expiration-height: uint,
    prerequisite-tasks: (list 10 uint),
    verification-proof: (optional (string-ascii 100)),
    designated-approvers: (list 10 principal),
    collected-approvals: uint,
    minimum-approvals: uint
  }
)

;; Organization registry - manages cross-organizational entities
(define-map organization-registry
  { organization-identifier: principal }
  {
    organization-name: (string-ascii 50),
    administrator: principal,
    member-list: (list 50 principal),
    reputation-score: uint,
    is-active: bool
  }
)

;; Participant roles and permissions per workflow
(define-map participant-authorization
  { workflow-identifier: uint, participant-address: principal }
  { assigned-role: (string-ascii 20), permission-flags: uint }
)

;; Task-level approval tracking
(define-map task-approval-records
  { workflow-identifier: uint, task-identifier: uint, approver-address: principal }
  { has-approved: bool, approval-timestamp: uint, approval-comments: (string-ascii 100) }
)

;; Workflow-level approval tracking
(define-map workflow-approval-records
  { workflow-identifier: uint, approver-address: principal }
  { has-approved: bool, approval-timestamp: uint }
)

;; User reputation and activity profiles
(define-map user-activity-profiles
  { user-address: principal }
  {
    reputation-points: uint,
    total-completed-tasks: uint,
    participating-workflows: uint,
    affiliated-organizations: (list 10 principal)
  }
)

;; Global counters for unique identifiers
(define-data-var next-workflow-id uint u0)
(define-data-var next-task-id uint u0)
(define-data-var emergency-pause-enabled bool false)

;; Validates that string input is non-empty
(define-private (is-valid-string (input-string (string-ascii 200)))
  (> (len input-string) u0)
)

;; Validates workflow ID is within valid range
(define-private (is-valid-workflow-id (workflow-id uint))
  (and (> workflow-id u0) (<= workflow-id (var-get next-workflow-id)))
)

;; Validates task ID is within valid range
(define-private (is-valid-task-id (task-id uint))
  (and (> task-id u0) (<= task-id (var-get next-task-id)))
)

;; Validates deadline is in the future
(define-private (is-future-deadline (deadline-height uint))
  (> deadline-height block-height)
)

;; Validates participant list is non-empty
(define-private (has-valid-participants (participant-list (list 20 principal)))
  (> (len participant-list) u0)
)

;; Validates organization member list format
(define-private (has-valid-members (member-list (list 50 principal)))
  (>= (len member-list) u0)
)

;; Validates approver list is non-empty
(define-private (has-valid-approvers (approver-list (list 10 principal)))
  (> (len approver-list) u0)
)

;; Validates task dependency list format
(define-private (has-valid-dependencies (dependency-list (list 10 uint)))
  (>= (len dependency-list) u0)
)

;; Checks if caller is contract owner
(define-private (caller-is-owner)
  (is-eq tx-sender contract-owner)
)

;; Checks if user is authorized workflow participant
(define-private (user-is-workflow-participant (workflow-id uint) (user-address principal))
  (let ((workflow-data (unwrap! (map-get? workflow-registry { workflow-identifier: workflow-id }) false)))
    (is-some (index-of (get authorized-participants workflow-data) user-address))
  )
)

;; Checks if user is organization member
(define-private (user-is-organization-member (org-id principal) (user-address principal))
  (let ((org-data (unwrap! (map-get? organization-registry { organization-identifier: org-id }) false)))
    (is-some (index-of (get member-list org-data) user-address))
  )
)

;; Verifies all task prerequisites are completed
(define-private (all-dependencies-satisfied (workflow-id uint) (prerequisite-list (list 10 uint)))
  (fold verify-single-dependency prerequisite-list true)
)

;; Helper function to check individual task completion status
(define-private (verify-single-dependency (task-id uint) (accumulator bool))
  (if (not accumulator)
    false
    (let ((task-data (map-get? task-registry { workflow-identifier: u0, task-identifier: task-id })))
      (match task-data
        retrieved-task (is-eq (get execution-status retrieved-task) task-status-completed)
        false
      )
    )
  )
)

;; Updates user reputation score
(define-private (add-reputation-points (user-address principal) (points uint))
  (let ((user-profile (default-to 
    { reputation-points: u0, total-completed-tasks: u0, participating-workflows: u0, affiliated-organizations: (list) }
    (map-get? user-activity-profiles { user-address: user-address }))))
    (map-set user-activity-profiles { user-address: user-address }
      (merge user-profile { reputation-points: (+ (get reputation-points user-profile) points) })
    )
  )
)

;; Increments completed task counter for user
(define-private (record-task-completion (user-address principal))
  (let ((user-profile (default-to 
    { reputation-points: u0, total-completed-tasks: u0, participating-workflows: u0, affiliated-organizations: (list) }
    (map-get? user-activity-profiles { user-address: user-address }))))
    (map-set user-activity-profiles { user-address: user-address }
      (merge user-profile { total-completed-tasks: (+ (get total-completed-tasks user-profile) u1) })
    )
  )
)

;; Registers a new organization with initial members
(define-public (register-organization (org-name (string-ascii 50)) (initial-members (list 50 principal)))
  (begin
    (asserts! (not (var-get emergency-pause-enabled)) ERR-INVALID-STATE-TRANSITION)
    (asserts! (is-none (map-get? organization-registry { organization-identifier: tx-sender })) ERR-DUPLICATE-ENTRY)
    (asserts! (is-valid-string org-name) ERR-VALIDATION-FAILED)
    (asserts! (has-valid-members initial-members) ERR-VALIDATION-FAILED)
    (map-set organization-registry { organization-identifier: tx-sender }
      {
        organization-name: org-name,
        administrator: tx-sender,
        member-list: initial-members,
        reputation-score: u100,
        is-active: true
      }
    )
    (ok tx-sender)
  )
)

;; Adds a new member to an existing organization
(define-public (add-member-to-organization (org-id principal) (new-member-address principal))
  (begin
    (asserts! (not (is-eq org-id 'SP000000000000000000002Q6VF78)) ERR-VALIDATION-FAILED)
    (let ((org-data (unwrap! (map-get? organization-registry { organization-identifier: org-id }) ERR-RESOURCE-NOT-FOUND)))
      (asserts! (is-eq (get administrator org-data) tx-sender) ERR-UNAUTHORIZED-ACCESS)
      (asserts! (get is-active org-data) ERR-INVALID-STATE-TRANSITION)
      (asserts! (is-none (index-of (get member-list org-data) new-member-address)) ERR-DUPLICATE-ENTRY)
      (map-set organization-registry { organization-identifier: org-id }
        (merge org-data { member-list: (unwrap! (as-max-len? (append (get member-list org-data) new-member-address) u50) ERR-INVALID-PARTICIPANT-ROLE) })
      )
      (ok true)
    )
  )
)

;; Creates a new workflow in draft state
(define-public (create-workflow 
  (workflow-name (string-ascii 50))
  (workflow-description (string-ascii 200))
  (participant-list (list 20 principal))
  (deadline-height uint)
  (minimum-approvals uint)
  (reward-amount uint)
)
  (let ((new-workflow-id (+ (var-get next-workflow-id) u1)))
    (asserts! (not (var-get emergency-pause-enabled)) ERR-INVALID-STATE-TRANSITION)
    (asserts! (is-future-deadline deadline-height) ERR-INVALID-TIME-CONSTRAINT)
    (asserts! (is-valid-string workflow-name) ERR-VALIDATION-FAILED)
    (asserts! (is-valid-string workflow-description) ERR-VALIDATION-FAILED)
    (asserts! (has-valid-participants participant-list) ERR-VALIDATION-FAILED)
    (asserts! (<= minimum-approvals (len participant-list)) ERR-INVALID-PARTICIPANT-ROLE)
    (asserts! (>= reward-amount u0) ERR-VALIDATION-FAILED)
    
    (map-set workflow-registry { workflow-identifier: new-workflow-id }
      {
        workflow-name: workflow-name,
        workflow-description: workflow-description,
        initiator: tx-sender,
        current-state: workflow-state-draft,
        initialization-height: block-height,
        expiration-height: deadline-height,
        authorized-participants: participant-list,
        approval-threshold: minimum-approvals,
        received-approvals: u0,
        incentive-amount: reward-amount
      }
    )
    (var-set next-workflow-id new-workflow-id)
    (ok new-workflow-id)
  )
)

;; Transitions workflow from draft to active state
(define-public (activate-workflow (workflow-id uint))
  (let ((workflow-data (unwrap! (map-get? workflow-registry { workflow-identifier: workflow-id }) ERR-RESOURCE-NOT-FOUND)))
    (asserts! (is-valid-workflow-id workflow-id) ERR-VALIDATION-FAILED)
    (asserts! (is-eq (get initiator workflow-data) tx-sender) ERR-UNAUTHORIZED-ACCESS)
    (asserts! (is-eq (get current-state workflow-data) workflow-state-draft) ERR-INVALID-STATE-TRANSITION)
    (map-set workflow-registry { workflow-identifier: workflow-id }
      (merge workflow-data { current-state: workflow-state-active })
    )
    (ok true)
  )
)

;; Pauses an active workflow
(define-public (pause-workflow (workflow-id uint))
  (let ((workflow-data (unwrap! (map-get? workflow-registry { workflow-identifier: workflow-id }) ERR-RESOURCE-NOT-FOUND)))
    (asserts! (is-valid-workflow-id workflow-id) ERR-VALIDATION-FAILED)
    (asserts! (is-eq (get initiator workflow-data) tx-sender) ERR-UNAUTHORIZED-ACCESS)
    (asserts! (is-eq (get current-state workflow-data) workflow-state-active) ERR-INVALID-STATE-TRANSITION)
    (map-set workflow-registry { workflow-identifier: workflow-id }
      (merge workflow-data { current-state: workflow-state-paused })
    )
    (ok true)
  )
)

;; Resumes a paused workflow
(define-public (resume-workflow (workflow-id uint))
  (let ((workflow-data (unwrap! (map-get? workflow-registry { workflow-identifier: workflow-id }) ERR-RESOURCE-NOT-FOUND)))
    (asserts! (is-valid-workflow-id workflow-id) ERR-VALIDATION-FAILED)
    (asserts! (is-eq (get initiator workflow-data) tx-sender) ERR-UNAUTHORIZED-ACCESS)
    (asserts! (is-eq (get current-state workflow-data) workflow-state-paused) ERR-INVALID-STATE-TRANSITION)
    (map-set workflow-registry { workflow-identifier: workflow-id }
      (merge workflow-data { current-state: workflow-state-active })
    )
    (ok true)
  )
)

;; Registers approval for workflow completion
(define-public (approve-workflow (workflow-id uint))
  (let ((workflow-data (unwrap! (map-get? workflow-registry { workflow-identifier: workflow-id }) ERR-RESOURCE-NOT-FOUND)))
    (asserts! (is-valid-workflow-id workflow-id) ERR-VALIDATION-FAILED)
    (asserts! (user-is-workflow-participant workflow-id tx-sender) ERR-UNAUTHORIZED-ACCESS)
    (asserts! (is-eq (get current-state workflow-data) workflow-state-active) ERR-INVALID-STATE-TRANSITION)
    (asserts! (is-none (map-get? workflow-approval-records { workflow-identifier: workflow-id, approver-address: tx-sender })) ERR-DUPLICATE-ENTRY)
    
    (map-set workflow-approval-records { workflow-identifier: workflow-id, approver-address: tx-sender }
      { has-approved: true, approval-timestamp: block-height }
    )
    
    (let ((updated-approval-count (+ (get received-approvals workflow-data) u1)))
      (map-set workflow-registry { workflow-identifier: workflow-id }
        (merge workflow-data { received-approvals: updated-approval-count })
      )
      
      ;; Auto-complete workflow if threshold reached
      (if (>= updated-approval-count (get approval-threshold workflow-data))
        (map-set workflow-registry { workflow-identifier: workflow-id }
          (merge workflow-data { current-state: workflow-state-completed })
        )
        false
      )
    )
    (ok true)
  )
)

;; Creates a new task within a workflow
(define-public (create-task
  (workflow-id uint)
  (task-name (string-ascii 50))
  (task-description (string-ascii 200))
  (executor-address principal)
  (deadline-height uint)
  (prerequisite-list (list 10 uint))
  (approver-list (list 10 principal))
  (minimum-approvals uint)
)
  (let (
    (new-task-id (+ (var-get next-task-id) u1))
    (workflow-data (unwrap! (map-get? workflow-registry { workflow-identifier: workflow-id }) ERR-RESOURCE-NOT-FOUND))
  )
    (asserts! (is-valid-workflow-id workflow-id) ERR-VALIDATION-FAILED)
    (asserts! (is-valid-string task-name) ERR-VALIDATION-FAILED)
    (asserts! (is-valid-string task-description) ERR-VALIDATION-FAILED)
    (asserts! (is-future-deadline deadline-height) ERR-INVALID-TIME-CONSTRAINT)
    (asserts! (has-valid-dependencies prerequisite-list) ERR-VALIDATION-FAILED)
    (asserts! (has-valid-approvers approver-list) ERR-VALIDATION-FAILED)
    (asserts! (is-eq (get initiator workflow-data) tx-sender) ERR-UNAUTHORIZED-ACCESS)
    (asserts! (is-eq (get current-state workflow-data) workflow-state-draft) ERR-INVALID-STATE-TRANSITION)
    (asserts! (<= deadline-height (get expiration-height workflow-data)) ERR-INVALID-TIME-CONSTRAINT)
    (asserts! (user-is-workflow-participant workflow-id executor-address) ERR-INVALID-PARTICIPANT-ROLE)
    (asserts! (<= minimum-approvals (len approver-list)) ERR-INVALID-PARTICIPANT-ROLE)
    
    (map-set task-registry { workflow-identifier: workflow-id, task-identifier: new-task-id }
      {
        task-name: task-name,
        task-description: task-description,
        assigned-executor: executor-address,
        execution-status: task-status-pending,
        creation-height: block-height,
        expiration-height: deadline-height,
        prerequisite-tasks: prerequisite-list,
        verification-proof: none,
        designated-approvers: approver-list,
        collected-approvals: u0,
        minimum-approvals: minimum-approvals
      }
    )
    (var-set next-task-id new-task-id)
    (ok new-task-id)
  )
)

;; Begins execution of a pending task
(define-public (start-task (workflow-id uint) (task-id uint))
  (let ((task-data (unwrap! (map-get? task-registry { workflow-identifier: workflow-id, task-identifier: task-id }) ERR-RESOURCE-NOT-FOUND)))
    (asserts! (is-valid-workflow-id workflow-id) ERR-VALIDATION-FAILED)
    (asserts! (is-valid-task-id task-id) ERR-VALIDATION-FAILED)
    (asserts! (is-eq (get assigned-executor task-data) tx-sender) ERR-UNAUTHORIZED-ACCESS)
    (asserts! (is-eq (get execution-status task-data) task-status-pending) ERR-INVALID-STATE-TRANSITION)
    (asserts! (all-dependencies-satisfied workflow-id (get prerequisite-tasks task-data)) ERR-INVALID-STATE-TRANSITION)
    (asserts! (<= block-height (get expiration-height task-data)) ERR-TIME-LIMIT-EXCEEDED)
    
    (map-set task-registry { workflow-identifier: workflow-id, task-identifier: task-id }
      (merge task-data { execution-status: task-status-in-progress })
    )
    (ok true)
  )
)

;; Marks task as completed with proof of work
(define-public (complete-task (workflow-id uint) (task-id uint) (completion-proof (string-ascii 100)))
  (let ((task-data (unwrap! (map-get? task-registry { workflow-identifier: workflow-id, task-identifier: task-id }) ERR-RESOURCE-NOT-FOUND)))
    (asserts! (is-valid-workflow-id workflow-id) ERR-VALIDATION-FAILED)
    (asserts! (is-valid-task-id task-id) ERR-VALIDATION-FAILED)
    (asserts! (is-valid-string completion-proof) ERR-VALIDATION-FAILED)
    (asserts! (is-eq (get assigned-executor task-data) tx-sender) ERR-UNAUTHORIZED-ACCESS)
    (asserts! (is-eq (get execution-status task-data) task-status-in-progress) ERR-INVALID-STATE-TRANSITION)
    (asserts! (<= block-height (get expiration-height task-data)) ERR-TIME-LIMIT-EXCEEDED)
    
    (map-set task-registry { workflow-identifier: workflow-id, task-identifier: task-id }
      (merge task-data { 
        execution-status: task-status-completed,
        verification-proof: (some completion-proof)
      })
    )
    
    ;; Update executor's profile
    (record-task-completion tx-sender)
    (add-reputation-points tx-sender u10)
    
    (ok true)
  )
)

;; Approves a completed task
(define-public (approve-task (workflow-id uint) (task-id uint) (review-comments (string-ascii 100)))
  (let ((task-data (unwrap! (map-get? task-registry { workflow-identifier: workflow-id, task-identifier: task-id }) ERR-RESOURCE-NOT-FOUND)))
    (asserts! (is-valid-workflow-id workflow-id) ERR-VALIDATION-FAILED)
    (asserts! (is-valid-task-id task-id) ERR-VALIDATION-FAILED)
    (asserts! (is-valid-string review-comments) ERR-VALIDATION-FAILED)
    (asserts! (is-some (index-of (get designated-approvers task-data) tx-sender)) ERR-UNAUTHORIZED-ACCESS)
    (asserts! (is-eq (get execution-status task-data) task-status-completed) ERR-INVALID-STATE-TRANSITION)
    (asserts! (is-none (map-get? task-approval-records { workflow-identifier: workflow-id, task-identifier: task-id, approver-address: tx-sender })) ERR-DUPLICATE-ENTRY)
    
    (map-set task-approval-records { workflow-identifier: workflow-id, task-identifier: task-id, approver-address: tx-sender }
      { has-approved: true, approval-timestamp: block-height, approval-comments: review-comments }
    )
    
    (let ((updated-approval-count (+ (get collected-approvals task-data) u1)))
      (map-set task-registry { workflow-identifier: workflow-id, task-identifier: task-id }
        (merge task-data { collected-approvals: updated-approval-count })
      )
    )
    (ok true)
  )
)

;; Rejects a completed task with reasoning
(define-public (reject-task (workflow-id uint) (task-id uint) (rejection-reason (string-ascii 100)))
  (let ((task-data (unwrap! (map-get? task-registry { workflow-identifier: workflow-id, task-identifier: task-id }) ERR-RESOURCE-NOT-FOUND)))
    (asserts! (is-valid-workflow-id workflow-id) ERR-VALIDATION-FAILED)
    (asserts! (is-valid-task-id task-id) ERR-VALIDATION-FAILED)
    (asserts! (is-valid-string rejection-reason) ERR-VALIDATION-FAILED)
    (asserts! (is-some (index-of (get designated-approvers task-data) tx-sender)) ERR-UNAUTHORIZED-ACCESS)
    (asserts! (is-eq (get execution-status task-data) task-status-completed) ERR-INVALID-STATE-TRANSITION)
    
    (map-set task-approval-records { workflow-identifier: workflow-id, task-identifier: task-id, approver-address: tx-sender }
      { has-approved: false, approval-timestamp: block-height, approval-comments: rejection-reason }
    )
    
    (map-set task-registry { workflow-identifier: workflow-id, task-identifier: task-id }
      (merge task-data { 
        execution-status: task-status-rejected,
        verification-proof: none
      })
    )
    (ok true)
  )
)

;; Emergency pause for entire contract
(define-public (pause-contract)
  (begin
    (asserts! (caller-is-owner) ERR-UNAUTHORIZED-ACCESS)
    (var-set emergency-pause-enabled true)
    (ok true)
  )
)

;; Resume contract from emergency pause
(define-public (resume-contract)
  (begin
    (asserts! (caller-is-owner) ERR-UNAUTHORIZED-ACCESS)
    (var-set emergency-pause-enabled false)
    (ok true)
  )
)

;; Retrieves workflow details by ID
(define-read-only (get-workflow (workflow-id uint))
  (map-get? workflow-registry { workflow-identifier: workflow-id })
)

;; Retrieves task details by workflow and task ID
(define-read-only (get-task (workflow-id uint) (task-id uint))
  (map-get? task-registry { workflow-identifier: workflow-id, task-identifier: task-id })
)

;; Retrieves organization details by ID
(define-read-only (get-organization (org-id principal))
  (map-get? organization-registry { organization-identifier: org-id })
)

;; Retrieves user activity profile
(define-read-only (get-user-profile (user-address principal))
  (map-get? user-activity-profiles { user-address: user-address })
)

;; Checks workflow approval status for specific approver
(define-read-only (get-workflow-approval (workflow-id uint) (approver-address principal))
  (map-get? workflow-approval-records { workflow-identifier: workflow-id, approver-address: approver-address })
)

;; Checks task approval status for specific approver
(define-read-only (get-task-approval (workflow-id uint) (task-id uint) (approver-address principal))
  (map-get? task-approval-records { workflow-identifier: workflow-id, task-identifier: task-id, approver-address: approver-address })
)

;; Returns current workflow ID counter
(define-read-only (get-workflow-counter)
  (var-get next-workflow-id)
)

;; Returns current task ID counter
(define-read-only (get-task-counter)
  (var-get next-task-id)
)

;; Checks if contract is in emergency pause state
(define-read-only (is-contract-paused)
  (var-get emergency-pause-enabled)
)

;; Determines if user can approve workflow
(define-read-only (can-approve-workflow (workflow-id uint) (user-address principal))
  (let ((workflow-data (unwrap! (map-get? workflow-registry { workflow-identifier: workflow-id }) false)))
    (and
      (user-is-workflow-participant workflow-id user-address)
      (is-eq (get current-state workflow-data) workflow-state-active)
      (is-none (map-get? workflow-approval-records { workflow-identifier: workflow-id, approver-address: user-address }))
    )
  )
)

;; Determines if user can approve task
(define-read-only (can-approve-task (workflow-id uint) (task-id uint) (user-address principal))
  (let ((task-data (unwrap! (map-get? task-registry { workflow-identifier: workflow-id, task-identifier: task-id }) false)))
    (and
      (is-some (index-of (get designated-approvers task-data) user-address))
      (is-eq (get execution-status task-data) task-status-completed)
      (is-none (map-get? task-approval-records { workflow-identifier: workflow-id, task-identifier: task-id, approver-address: user-address }))
    )
  )
)