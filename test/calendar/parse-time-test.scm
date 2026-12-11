;; Tests for `(schemacs calendar parse-time)', every expectation Emacs
;; 31.1's own `(parse-time-string ...)`, measured first:
;;
;;   (parse-time-string "2020-01-15T16:12:21-08:00")
;;     -> (21 12 16 15 1 2020 nil -1 -28800)
;;   (parse-time-string "Wed, 15 Jan 2020 16:12:21 -0800")
;;     -> (21 12 16 15 1 2020 3 -1 -28800)
;;   (parse-time-string "2020-01-15 16:12")
;;     -> (0 12 16 15 1 2020 nil -1 nil)
;;   (parse-time-string "Jan 15 20 16:12:21 GMT")
;;     -> (21 12 16 15 1 2020 nil nil 0)
;;   (date-to-time "2020-01-15T16:12:21-08:00") -> 1579133541
;;-------------------------------------------------------------
(import
 (scheme base)
 (only (srfi 64) test-equal test-begin test-end)
 (only (schemacs calendar parse-time)
       parse-time-string parse-iso8601-time-string parse-time-tokenize)
 (only (schemacs calendar time-date) date-to-time)
 (only (schemacs timefns) float-time))

(test-begin "schemacs_calendar_parse_time")

(test-equal "ISO 8601 first"
  '(21 12 16 15 1 2020 #f -1 -28800)
  (parse-time-string "2020-01-15T16:12:21-08:00"))
(test-equal "then the RFC 822 tokenizer"
  '(21 12 16 15 1 2020 3 -1 -28800)
  (parse-time-string "Wed, 15 Jan 2020 16:12:21 -0800"))
(test-equal "day, month and year without a weekday"
  '(#f #f #f 15 1 2020 #f -1 #f)
  (parse-time-string "15 Jan 2020"))
(test-equal "a time separated by a space"
  '(0 12 16 15 1 2020 #f -1 #f)
  (parse-time-string "2020-01-15 16:12"))
(test-equal "a two-digit year and an alphabetic zone"
  '(21 12 16 15 1 2020 #f #f 0)
  (parse-time-string "Jan 15 20 16:12:21 GMT"))
(test-equal "tokenizing"
  '("ed" 15 "an" 2020 "16:12:21" "-0800")
  (parse-time-tokenize "Wed, 15 Jan 2020 16:12:21 -0800"))
(test-equal "date-to-time reads the same string"
  1579133541.0
  (float-time (date-to-time "2020-01-15T16:12:21-08:00")))
(test-equal "parse-iso8601-time-string answers a time"
  1579133541.0
  (float-time (parse-iso8601-time-string "2020-01-15T16:12:21-08:00")))

(test-end "schemacs_calendar_parse_time")
