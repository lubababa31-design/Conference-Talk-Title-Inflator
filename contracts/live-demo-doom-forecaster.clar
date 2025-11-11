;; Live Demo Doom Forecaster Contract
;; Predicts when Wi-Fi dies within the first slide

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-ALREADY-EXISTS (err u101))
(define-constant ERR-NOT-FOUND (err u102))
(define-constant ERR-INVALID-INPUT (err u103))
(define-constant ERR-DEMO-IN-PROGRESS (err u104))
(define-constant ERR-DEMO-COMPLETED (err u105))

;; Base risk factors (scaled by 100 for precision)
(define-constant BASE-WIFI-RISK u3000) ;; 30%
(define-constant RISK-PER-ATTENDEE u10) ;; 0.1% per person
(define-constant RISK-PER-SLIDE u50) ;; 0.5% per slide
(define-constant MAX-RISK u9500) ;; 95% max

;; Data Variables
(define-data-var total-demos uint u0)
(define-data-var total-predictions uint u0)
(define-data-var correct-predictions uint u0)
(define-data-var venue-risk-modifier uint u100)
(define-data-var time-of-day-risk uint u100)

;; Data Maps
(define-map demos
  { demo-id: uint }
  {
    presenter: principal,
    title: (string-ascii 100),
    total-slides: uint,
    venue-size: uint,
    attendee-count: uint,
    scheduled-time: uint,
    status: (string-ascii 20),
    actual-failure-slide: (optional uint),
    predicted-failure-slide: (optional uint),
    overall-risk-score: uint,
    created-at: uint
  }
)

(define-map slide-predictions
  { demo-id: uint, slide-number: uint }
  {
    failure-probability: uint,
    risk-factors: (list 5 uint),
    confidence-level: uint,
    timestamp: uint
  }
)

(define-map venue-history
  { venue-id: uint }
  {
    total-demos: uint,
    failed-demos: uint,
    average-failure-slide: uint,
    reliability-score: uint
  }
)

(define-map presenter-stats
  { presenter: principal }
  {
    total-demos: uint,
    successful-demos: uint,
    failed-demos: uint,
    average-prediction-accuracy: uint
  }
)

(define-map prediction-history
  { prediction-id: uint }
  {
    demo-id: uint,
    predicted-risk: uint,
    actual-outcome: bool,
    accuracy-score: uint,
    timestamp: uint
  }
)

;; Read-only functions
(define-read-only (get-demo (demo-id uint))
  (map-get? demos { demo-id: demo-id })
)

(define-read-only (get-slide-prediction (demo-id uint) (slide-number uint))
  (map-get? slide-predictions { demo-id: demo-id, slide-number: slide-number })
)

(define-read-only (get-presenter-stats (presenter principal))
  (default-to
    { total-demos: u0, successful-demos: u0, failed-demos: u0, average-prediction-accuracy: u0 }
    (map-get? presenter-stats { presenter: presenter })
  )
)

(define-read-only (get-venue-history (venue-id uint))
  (map-get? venue-history { venue-id: venue-id })
)

(define-read-only (get-prediction-accuracy)
  (let
    (
      (total (var-get total-predictions))
      (correct (var-get correct-predictions))
    )
    (if (is-eq total u0)
      u0
      (/ (* correct u10000) total)
    )
  )
)

(define-read-only (get-total-demos)
  (var-get total-demos)
)

(define-read-only (calculate-base-risk (attendee-count uint) (slide-number uint))
  (let
    (
      (attendee-risk (* attendee-count RISK-PER-ATTENDEE))
      (slide-risk (* slide-number RISK-PER-SLIDE))
      (total-risk (+ (+ BASE-WIFI-RISK attendee-risk) slide-risk))
    )
    (if (> total-risk MAX-RISK)
      MAX-RISK
      total-risk
    )
  )
)

(define-read-only (calculate-failure-probability 
  (attendee-count uint) 
  (slide-number uint) 
  (venue-modifier uint)
  (time-modifier uint))
  (let
    (
      (base-risk (calculate-base-risk attendee-count slide-number))
      (modified-risk (/ (* base-risk venue-modifier time-modifier) u10000))
    )
    (if (> modified-risk MAX-RISK)
      MAX-RISK
      modified-risk
    )
  )
)

;; Public functions
(define-public (register-demo 
  (title (string-ascii 100))
  (total-slides uint)
  (venue-size uint)
  (attendee-count uint)
  (scheduled-time uint))
  (let
    (
      (new-id (+ (var-get total-demos) u1))
      (caller tx-sender)
      (risk-score (calculate-base-risk attendee-count u1))
    )
    (asserts! (> total-slides u0) ERR-INVALID-INPUT)
    (asserts! (> (len title) u0) ERR-INVALID-INPUT)
    
    (map-set demos
      { demo-id: new-id }
      {
        presenter: caller,
        title: title,
        total-slides: total-slides,
        venue-size: venue-size,
        attendee-count: attendee-count,
        scheduled-time: scheduled-time,
        status: "registered",
        actual-failure-slide: none,
        predicted-failure-slide: none,
        overall-risk-score: risk-score,
        created-at: stacks-block-height
      }
    )
    
    (var-set total-demos new-id)
    
    (update-presenter-stats caller "register")
    
    (ok new-id)
  )
)

(define-public (predict-slide-failure (demo-id uint) (slide-number uint))
  (let
    (
      (demo (unwrap! (get-demo demo-id) ERR-NOT-FOUND))
      (venue-mod (var-get venue-risk-modifier))
      (time-mod (var-get time-of-day-risk))
      (probability (calculate-failure-probability 
        (get attendee-count demo)
        slide-number
        venue-mod
        time-mod))
      (confidence (calculate-confidence slide-number (get total-slides demo)))
      (risk-factors (list 
        BASE-WIFI-RISK
        (* (get attendee-count demo) RISK-PER-ATTENDEE)
        (* slide-number RISK-PER-SLIDE)
        venue-mod
        time-mod))
    )
    (asserts! (<= slide-number (get total-slides demo)) ERR-INVALID-INPUT)
    
    (map-set slide-predictions
      { demo-id: demo-id, slide-number: slide-number }
      {
        failure-probability: probability,
        risk-factors: risk-factors,
        confidence-level: confidence,
        timestamp: stacks-block-height
      }
    )
    
    (if (and 
      (is-eq slide-number u1)
      (is-none (get predicted-failure-slide demo)))
      (map-set demos
        { demo-id: demo-id }
        (merge demo { predicted-failure-slide: (some slide-number) })
      )
      true
    )
    
    (var-set total-predictions (+ (var-get total-predictions) u1))
    
    (ok {
      slide-number: slide-number,
      failure-probability: probability,
      confidence-level: confidence
    })
  )
)

(define-public (record-demo-outcome (demo-id uint) (failed bool) (failure-slide (optional uint)))
  (let
    (
      (demo (unwrap! (get-demo demo-id) ERR-NOT-FOUND))
      (caller tx-sender)
      (predicted-slide (get predicted-failure-slide demo))
    )
    (asserts! (is-eq (get presenter demo) caller) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status demo) "registered") ERR-DEMO-COMPLETED)
    
    (map-set demos
      { demo-id: demo-id }
      (merge demo {
        status: "completed",
        actual-failure-slide: failure-slide
      })
    )
    
    (let
      (
        (prediction-accurate (is-prediction-accurate predicted-slide failure-slide))
      )
      (if prediction-accurate
        (var-set correct-predictions (+ (var-get correct-predictions) u1))
        true
      )
      
      (if failed
        (update-presenter-stats caller "failed")
        (update-presenter-stats caller "success")
      )
      
      (ok {
        demo-id: demo-id,
        prediction-accurate: prediction-accurate,
        overall-accuracy: (get-prediction-accuracy)
      })
    )
  )
)

(define-public (update-venue-risk-modifier (new-modifier uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (> new-modifier u0) ERR-INVALID-INPUT)
    (asserts! (<= new-modifier u500) ERR-INVALID-INPUT)
    (var-set venue-risk-modifier new-modifier)
    (ok new-modifier)
  )
)

(define-public (update-time-risk-modifier (new-modifier uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (> new-modifier u0) ERR-INVALID-INPUT)
    (asserts! (<= new-modifier u300) ERR-INVALID-INPUT)
    (var-set time-of-day-risk new-modifier)
    (ok new-modifier)
  )
)

(define-public (record-venue-history 
  (venue-id uint) 
  (total-demos-count uint) 
  (failed-demos-count uint)
  (avg-failure-slide uint))
  (let
    (
      (reliability (calculate-venue-reliability total-demos-count failed-demos-count))
    )
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (>= total-demos-count failed-demos-count) ERR-INVALID-INPUT)
    
    (map-set venue-history
      { venue-id: venue-id }
      {
        total-demos: total-demos-count,
        failed-demos: failed-demos-count,
        average-failure-slide: avg-failure-slide,
        reliability-score: reliability
      }
    )
    
    (ok reliability)
  )
)

;; Private functions
(define-private (calculate-confidence (slide-number uint) (total-slides uint))
  (if (is-eq total-slides u0)
    u5000
    (let
      (
        (progress (/ (* slide-number u10000) total-slides))
      )
      (if (< progress u2000)
        u9000
        (if (< progress u5000)
          u7000
          u5000
        )
      )
    )
  )
)

(define-private (is-prediction-accurate (predicted (optional uint)) (actual (optional uint)))
  (match predicted
    pred-val
      (match actual
        act-val (is-eq pred-val act-val)
        false
      )
    (is-none actual)
  )
)

(define-private (calculate-venue-reliability (total uint) (failed uint))
  (if (is-eq total u0)
    u5000
    (let
      (
        (success-rate (/ (* (- total failed) u10000) total))
      )
      success-rate
    )
  )
)

(define-private (update-presenter-stats (presenter principal) (action (string-ascii 20)))
  (let
    (
      (stats (get-presenter-stats presenter))
    )
    (if (is-eq action "register")
      (map-set presenter-stats
        { presenter: presenter }
        (merge stats { total-demos: (+ (get total-demos stats) u1) })
      )
      (if (is-eq action "success")
        (map-set presenter-stats
          { presenter: presenter }
          (merge stats { successful-demos: (+ (get successful-demos stats) u1) })
        )
        (map-set presenter-stats
          { presenter: presenter }
          (merge stats { failed-demos: (+ (get failed-demos stats) u1) })
        )
      )
    )
    true
  )
)

;; title: live-demo-doom-forecaster
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

