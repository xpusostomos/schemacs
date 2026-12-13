(import
 (scheme base)
 (only (srfi 64) test-equal test-begin test-end)
 (only (schemacs timefns) current-time-zone)
 (only (schemacs timezone)
       timezone-world-timezones timezone-months-assoc
       timezone-make-date-arpa-standard timezone-make-date-sortable
       timezone-make-arpa-date timezone-make-sortable-date
       timezone-make-time-string timezone-parse-date timezone-parse-time
       timezone-zone-to-minute timezone-time-from-absolute
       timezone-time-zone-from-absolute timezone-fix-time
       timezone-last-day-of-month timezone-leap-year-p timezone-day-number
       timezone-absolute-from-gregorian))

;; Tests for `(schemacs timezone)' - `lisp/timezone.el'. Every
;; expectation is GNU Emacs 31.1's own answer for the same call,
;; measured in `emacs -Q --batch'. A zone list is Emacs's
;; `(OFFSET NAME)'; this tree's nil is `#f'.

(test-begin "schemacs_timezone")

(test-equal "the obsolete world time zone table"
  900
  (cdr (assoc "JST" timezone-world-timezones)))

(test-equal "the month table"
  12
  (cdr (assoc "DEC" timezone-months-assoc)))

;;
;; Parsers
;;

(test-equal "parse-date: RFC style with a zone"
  #("2010" "9" "12" "12:00:00" "+0200")
  (timezone-parse-date "Sun, 12 Sep 2010 12:00:00 +0200"))

(test-equal "parse-date: numeric month spans two digits"
  #("1996" "06" "24" "21:13:12" "GMT")
  (timezone-parse-date "1996-06-24 21:13:12 GMT"))

(test-equal "parse-date: the compact ISO form"
  #("1996" "06" "24" "211312" #f)
  (timezone-parse-date "19960624T211312"))

(test-equal "parse-date: an unparsable date is the zero vector"
  #("0" "0" "0" "0" #f)
  (timezone-parse-date "not a date"))

(test-equal "parse-date: HH:MM:SS"
  #("10" "59" "12")
  (timezone-parse-time "10:59:12"))

(test-equal "parse-time: HH:MM fills seconds with 0"
  #("10" "59" "0")
  (timezone-parse-time "10:59"))

(test-equal "parse-time: HHMMSS"
  #("10" "59" "12")
  (timezone-parse-time "105912"))

(test-equal "parse-time: HHMM"
  #("10" "59" "0")
  (timezone-parse-time "1059"))

;;
;; Zones
;;

(test-equal "zone-to-minute: a name"
  540
  (timezone-zone-to-minute "JST"))

(test-equal "zone-to-minute: a +-HHMM integer"
  330
  (timezone-zone-to-minute 530))

(test-equal "zone-to-minute: a current-time-zone list"
  420
  (timezone-zone-to-minute (list 25200 "+07")))

;;
;; Calendar helpers
;;

(test-equal "last-day-of-month: a leap February"
  29
  (timezone-last-day-of-month 2 2000))

(test-equal "last-day-of-month: an ordinary February"
  28
  (timezone-last-day-of-month 2 1900))

(test-equal "leap-year-p: 1900 is not, 2000 is"
  (list #f #t)
  (list (timezone-leap-year-p 1900) (timezone-leap-year-p 2000)))

(test-equal "day-number"
  366
  (timezone-day-number 12 31 2000))

(test-equal "absolute-from-gregorian: the epoch is 719163"
  719163
  (timezone-absolute-from-gregorian 1 1 1970))

;;
;; Constructors
;;

(test-equal "make-time-string zero-pads"
  "03:04:05"
  (timezone-make-time-string 3 4 5))

(test-equal "make-sortable-date"
  "2010091210:00:00"
  (timezone-make-sortable-date 2010 9 12 "10:00:00"))

(test-equal "make-arpa-date"
  "12 Sep 2010 10:00:00 +0000"
  (timezone-make-arpa-date 2010 9 12 "10:00:00" (list 0 "GMT")))

(test-equal "make-arpa-date: no zone prints nil, as Emacs does"
  "12 Sep 2010 10:00:00 nil"
  (timezone-make-arpa-date 2010 9 12 "10:00:00"))

(test-equal "make-date-arpa-standard converts to GMT"
  "12 Sep 2010 10:00:00 +0000"
  (timezone-make-date-arpa-standard "Sun, 12 Sep 2010 12:00:00 +0200"
                                    #f (list 0 "GMT")))

(test-equal "make-date-sortable converts to GMT"
  "2010091210:00:00"
  (timezone-make-date-sortable "Sun, 12 Sep 2010 12:00:00 +0200"
                               #f (list 0 "GMT")))

;;
;; fix-time, for every date style Emacs documents
;;

(test-equal "fix-time: style 1"
  #(1989 4 14 3 20 0 (0 "GMT"))
  (timezone-fix-time "14 Apr 89 03:20 GMT" #f (list 0 "GMT")))

(test-equal "fix-time: style 2"
  #(1989 3 17 4 1 0 (0 "GMT"))
  (timezone-fix-time "Fri, 17 Mar 89 4:01 GMT" #f (list 0 "GMT")))

(test-equal "fix-time: style 3"
  #(1989 1 16 16 12 0 (0 "GMT"))
  (timezone-fix-time "Mon Jan 16 16:12 1989" #f (list 0 "GMT")))

(test-equal "fix-time: style 4 with a zone"
  #(1992 5 6 16 41 0 (0 "GMT"))
  (timezone-fix-time "6 May 1992 1641-JST (Wednesday)" #f (list 0 "GMT")))

(test-equal "fix-time: style 5 with a fractional second"
  #(1993 8 22 10 59 12 (0 "GMT"))
  (timezone-fix-time "22-AUG-1993 10:59:12.82" #f (list 0 "GMT")))

(test-equal "fix-time: style 6"
  #(1991 4 11 15 17 12 (0 "GMT"))
  (timezone-fix-time "Thu, 11 Apr 16:17:12 91 MET" #f (list 0 "GMT")))

(test-equal "fix-time: style 7"
  #(1992 7 6 15 47 20 (0 "GMT"))
  (timezone-fix-time "Mon, 6 Jul 16:47:20 T 1992 MET" #f (list 0 "GMT")))

(test-equal "fix-time: style 8"
  #(1996 6 24 21 13 12 (0 "GMT"))
  (timezone-fix-time "1996-06-24 21:13:12 GMT" #f (list 0 "GMT")))

(test-equal "fix-time: a numeric zone is applied"
  #(1996 6 24 19 13 0 (0 "GMT"))
  (timezone-fix-time "1996-06-24 21:13 +0200" #f (list 0 "GMT")))

(test-equal "fix-time: style 10"
  #(1996 6 24 21 13 12 (0 "GMT"))
  (timezone-fix-time "19960624T211312" #f (list 0 "GMT")))

;;
;; Absolute time helpers
;;

(test-equal "time-from-absolute: the epoch"
  0
  (timezone-time-from-absolute 719163 0))

(test-equal "time-from-absolute: a day and a minute later"
  86460
  (timezone-time-from-absolute 719164 60))

(test-equal "time-zone-from-absolute agrees with current-time-zone"
  (current-time-zone 0)
  (timezone-time-zone-from-absolute 719163 0))

(test-end "schemacs_timezone")
