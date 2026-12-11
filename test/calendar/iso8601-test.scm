;; Tests for `(schemacs calendar iso8601)'. Every expectation is Emacs
;; 31.1's own `(iso8601-parse ...)` answer, measured first:
;;
;;   (iso8601-parse "2008-03-02T13:47:30-08:00")
;;     -> (30 47 13 2 3 2008 nil -1 -28800)
;;   (iso8601-parse "2008W32") -> (nil nil nil 3 8 2008 nil -1 nil)
;;   (iso8601-parse-interval "P1Y2M10DT2H30M/2008W32T153000-01")
;;     -> ((0 0 13 24 5 2007 nil -1 -3600)
;;         (0 30 15 3 8 2008 nil -1 -3600)
;;         (0 30 2 10 2 1 nil -1 nil))
;;
;; Nil is #f here, and every row below writes it so; a decoded time's
;; two nils (nil and '()) are compared as one by the suite's data.
;;-------------------------------------------------------------
(import
 (scheme base)
 (only (srfi 64) test-equal test-assert test-begin test-end)
 (only (schemacs calendar iso8601)
       iso8601-parse iso8601-parse-date iso8601-parse-time
       iso8601-parse-zone iso8601-parse-duration iso8601-parse-interval
       iso8601-valid-p))

(test-begin "schemacs_calendar_iso8601")

(test-equal "a date and time with a zone"
  '(30 47 13 2 3 2008 #f -1 -28800)
  (iso8601-parse "2008-03-02T13:47:30-08:00"))
(test-equal "a bare calendar date"
  '(#f #f #f 15 1 2020 #f -1 #f)
  (iso8601-parse "2020-01-15"))
(test-equal "a week date"
  '(#f #f #f 3 8 2008 #f -1 #f)
  (iso8601-parse "2008W32"))
(test-equal "an ordinal date"
  '(#f #f #f 21 8 2008 #f -1 #f)
  (iso8601-parse "2008-234"))
(test-equal "a time without a zone is unknown DST"
  '(21 12 16 15 1 2020 #f -1 #f)
  (iso8601-parse "2020-01-15T16:12:21"))
(test-equal "Z is standard time"
  '(21 12 16 15 1 2020 #f #f 0)
  (iso8601-parse "2020-01-15T16:12:21Z"))
(test-equal "the date parser alone"
  '(#f #f #f 15 1 2020 #f -1 #f)
  (iso8601-parse-date "2020-01-15"))
(test-equal "the time parser alone"
  '(21 12 16 #f #f #f #f -1 #f)
  (iso8601-parse-time "16:12:21"))
(test-equal "a zone in minutes"
  '(-480 0 330)
  (list (iso8601-parse-zone "-08:00") (iso8601-parse-zone "Z")
        (iso8601-parse-zone "+05:30")))
(test-equal "durations"
  '((5 30 12 4 6 3 #f -1 #f)
    (#f #f #f 14 #f #f #f -1 #f)
    (0 0 0 0 1 0 #f -1 #f))
  (list (iso8601-parse-duration "P3Y6M4DT12H30M5S")
        (iso8601-parse-duration "P2W")
        (iso8601-parse-duration "P1M")))
(test-equal "an interval of a duration and an end"
  '((0 0 13 24 5 2007 #f -1 -3600)
    (0 30 15 3 8 2008 #f -1 -3600)
    (0 30 2 10 2 1 #f -1 #f))
  (iso8601-parse-interval "P1Y2M10DT2H30M/2008W32T153000-01"))
(test-equal "validity"
  '(#t #f)
  (list (if (iso8601-valid-p "2020-01-15") #t #f)
        (if (iso8601-valid-p "not a date") #t #f)))

(test-end "schemacs_calendar_iso8601")
