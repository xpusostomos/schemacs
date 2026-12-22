(import
 (scheme base)
 (scheme char)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs timefns) decode-time current-time format-time-string
       time-convert make-lisp-time lisp-time-arguments
       time-less-p time-equal-p float-time current-time-string
       time-add time-subtract encode-time set-time-zone-rule)
 (only (schemacs simple) decoded-time-second decoded-time-minute
       decoded-time-hour decoded-time-day decoded-time-month
       decoded-time-year decoded-time-weekday decoded-time-dst
       decoded-time-zone)
 )

;; timefns.c's tests: the Lisp time and what is asked of it.
;;
;; Every expectation is what `emacs -Q --batch' answers on this machine
;; for the same call - the format string tests in the machine's own
;; locale and zone (UTC+7), which is the point of them: a table of
;; month names written out here would pass in English and be wrong
;; everywhere else, and the values below come from SRFI-19's locale
;; tables and `localtime', not from a table of ours.
;;
;; A time of zero seconds is 1970-01-01 00:00:00 UTC, which is
;; 1970-01-01 07:00 here.

(test-begin "schemacs_editor_timefns")

;; ------------------------------------------------------------------
;; the shape

(test-equal "a time is the four-element list `current-time' answers with"
  4
  (length (current-time)))

(test-equal "`make_lisp_time': the seconds split into HIGH and LOW, the
rest into USEC and PSEC" '(1 0 500000 0)
  (make-lisp-time 65536 500000000))

(test-equal "`make_lisp_time' splits the nanoseconds into USEC and PSEC"
  '(0 0 1 0)
  (make-lisp-time 0 1000))

;; ------------------------------------------------------------------
;; float-time, time-less-p

(test-equal "float-time of 65536 seconds" 65536.0
  (float-time '(1 0 0 0)))

;; a plain number is a number of seconds, which is the C's reading
(test-equal '(#t #f #f #t)
  (list (time-less-p -1 0)
        (time-less-p '(0 0 0 0) 0)      ; equal, so not less
        (time-less-p 0 '(0 0 0 0))
        (time-less-p 0 1)))

;; the nanoseconds decide when the seconds are equal
(test-equal '(#t #f)
  (list (time-less-p '(0 0 0 0) '(0 0 0 1))
        (time-less-p '(0 0 0 1) '(0 0 0 0))))

;; A `(TICKS . HZ)' pair is TICKS/HZ *seconds*. It used to be read as
;; though the picosecond total were the seconds, which is 10^12 out: it
;; answered 1.0 for a picosecond and 1e14 for a hundred seconds. Every
;; number here is `emacs -Q --batch''s.
(test-equal '(1e-12 100.0 0.5 1.0)
  (list (float-time '(1 . 1000000000000))
        (float-time '(100 . 1))
        (float-time '(1 . 2))
        (float-time '(1 . 1))))

;; The old-style list forms `(A B)`, `(A B C)`, `(A B . C)` and
;; `(A B C D)`; the two-element form is what Tramp's time sentinels use.
;; All answers are `emacs -Q --batch''s.
(test-equal '(1e-09 -1.0 65536.0 65536.5)
  (list (float-time '(0 0 0 1000))
        (float-time '(-1 65535))
        (float-time '(0 65536))
        (float-time '(0 65536 500000 0))))
(test-equal '(#t #t #f)
  (list (time-equal-p '(-1 65535) -1)
        (time-equal-p '(0 0 0 1000) '(0 0 0 1000))
        (time-equal-p '(0 0 0 1000) '(-1 65535))))

;; ------------------------------------------------------------------
;; time-equal-p

;; The nil rule comes first in the C, and it is not the comparison's
;; business: nil means "the current time" to everything else here, so
;; `(time-equal-p nil NOW)' would be true if it were left to the times.
(test-equal '(#t #f #f #t)
  (list (time-equal-p #f #f)
        (time-equal-p #f 0)
        (time-equal-p 0 #f)
        (time-equal-p 0 0)))

;; The same instant in two spellings is equal, and a different one is not.
(test-equal '(#t #t #t #f)
  (list (time-equal-p '(1 . 1) '(1 . 1))
        (time-equal-p '(0 1000 0 0) '(1000 . 1))
        (time-equal-p 1.0 1)
        (time-equal-p '(0 1000 0 0) '(0 1000 0 1))))

;; ------------------------------------------------------------------
;; time-subtract

;; "If B is nil, it defaults to the current time" - and with both nil
;; the two reads of the clock are two reads, so the answer is a
;; microsecond or two apart, not a reliable zero. That is Emacs's shape
;; too, so the pair here is explicit.

;; "a difference is a Lisp time, as Emacs 31's is" - measured, Emacs
;; answers the same list for the same pair
(test-equal '(0 65532 999996 999997)
  (time-subtract '(1 2 3 4) '(0 5 6 7)))

;; a borrow goes the right way: ten seconds less three and a half is six
;; and a half, not six and a negative half
(test-equal '(0 6 500000 0)
  (time-subtract '(0 10 0 0) '(0 3 500000 0)))

;; and going backwards the seconds go negative with a positive
;; fraction, which is the C's normalisation - Emacs answers this list
(test-equal '(-1 65534 500000 0)
  (time-subtract '(0 0 0 0) '(0 1 500000 0)))

;; ------------------------------------------------------------------
;; format-time-string

(test-equal "the two formats `ls-lisp-format-time-list' holds"
  '("Jan  1 07:00" "Jan  1  1970")
  (list (format-time-string "%b %e %H:%M" '(0 0 0 0))
        (format-time-string "%b %e  %Y" '(0 0 0 0))))

(test-equal "the ISO formats, which a locale chooses"
  '("01-01 07:00" "1970-01-01 ")
  (list (format-time-string "%m-%d %H:%M" '(0 0 0 0))
        (format-time-string "%Y-%m-%d " '(0 0 0 0))))

;; "the directives Emacs has and SRFI-19 does not" - the four written
;; out, plus the ones both have
(test-equal "19 am 1970-01-01 % 1 +07 +0700 001"
  (format-time-string "%C %P %F %% %q %Z %z %j" '(0 0 0 0)))

;; "an unknown directive stands for itself" - measured: Emacs answers
;; "%Q" for "%Q", so the `%' is kept
(test-equal "%Q"
  (format-time-string "%Q" '(0 0 0 0)))

;; ZONE: an integer offset and the `(OFFSET NAME)' list
;; `current-time-zone' answers. Emacs's answers, measured.
(test-equal '("+0100|+01" "+0100|ABC" "+0000|GMT" "+0000|GMT"
              "-0500|-05" "+0130|+0130")
  (list (format-time-string "%z|%Z" 0 3600)
        (format-time-string "%z|%Z" 0 (list 3600 "ABC"))
        (format-time-string "%z|%Z" 0 0)
        (format-time-string "%z|%Z" 0 #t)
        (format-time-string "%z|%Z" 0 -18000)
        (format-time-string "%z|%Z" 0 5400)))

(test-equal "1970-01-01 01:00:00"
  (format-time-string "%Y-%m-%d %H:%M:%S" 0 (list 3600 "ABC")))

;; a nil TIME is the current time, which is what the C's nil means
(test-equal (format-time-string "%Y" (current-time))
  (format-time-string "%Y"))

;; the quarter of the year, for a date either side of a boundary
(test-equal '("1" "3" "3" "4")
  (list (format-time-string "%q" '(0 0 0 0))       ; 1970-01-01
        (format-time-string "%q" '(27216 0 0 0))   ; 2026-07-01
        (format-time-string "%q" '(27300 0 0 0))   ; 2026-09-29
        (format-time-string "%q" (current-time))))

;; `%N' is the nanosecond, `%6N' the microsecond (measured on Emacs 31.1).
(test-equal '("123456789|123456|123" "03:02:00.000000 ")
  (list (format-time-string "%N|%6N|%3N" '(0 0 123456 789000))
        (format-time-string "%T.%6N " (encode-time 0 2 3 4 5 2024))))

;; `decode-time' (`timefns.c:1508'), measured on Emacs 31.1:
;; (0 0 0 1 1 1970 4 nil 0) in Universal Time and
;; (0 0 23 31 12 1969 3 nil -3600) for an hour west
(test-equal "decoding the epoch in Universal Time"
  '(0 0 0 1 1 1970 4 #f 0)
  (decode-time 0 #t))
(test-equal "an integer zone shifts the fields and is the UTCOFF"
  '(0 0 23 31 12 1969 3 #f -3600)
  (decode-time 0 -3600))
(test-equal "the accessors read the members"
  '(0 0 0 1 1 1970 4 #f 0)
  (let ((dt (decode-time 0 #t)))
    (list (decoded-time-second dt)
          (decoded-time-minute dt)
          (decoded-time-hour dt)
          (decoded-time-day dt)
          (decoded-time-month dt)
          (decoded-time-year dt)
          (decoded-time-weekday dt)
          (decoded-time-dst dt)
          (decoded-time-zone dt))))
(test-equal "a nil decoded time reads as nil"
  '(#f #f #f)
  (list (decoded-time-month #f) (decoded-time-day #f)
        (decoded-time-year #f)))


;;----------------------------------------------------------------
;; `encode-time' (`timefns.c:1662'), and the `time-convert` form it
;; shares with `decoded-time-add`. Measured on Emacs 31.1 in this
;; machine's +07 zone:
;;
;;   (float-time (encode-time (list 0 0 12 1 1 2020 nil -1 nil)))
;;     -> 1577854800
;;   ... ZONE 3600 -> 1577878200; ZONE t -> 1577880000
;;   (time-convert 0 t) -> (0 . 1)
;;----------------------------------------------------------------
(test-end "schemacs_editor_timefns")

(test-begin "schemacs_editor_timefns_encode")

(test-equal "encode-time, local, a fixed offset and UTC"
  '(1577854800 1577878200 1577880000)
  (list (exact (round (float-time
                       (encode-time (list 0 0 12 1 1 2020 #f -1 #f)))))
        (exact (round (float-time
                       (encode-time (list 0 30 12 1 1 2020 #f -1 3600)))))
        (exact (round (float-time
                       (encode-time (list 0 0 12 1 1 2020 #f -1 #t)))))))
(test-equal "a whole second's (TICKS . HZ) is (SECS . 1)"
  '(0 . 1)
  (time-convert 0 #t))
(test-equal "and time-add of two whole times is an integer"
  2
  (time-add (time-convert 0 #t) (time-convert 2 #t)))

(test-end "schemacs_editor_timefns_encode")

;;------------------------------------------------------------------
;; `set-time-zone-rule' (`timefns.c:1967')
;;------------------------------------------------------------------
;; Emacs's function changes the C library's TZ (not `process-environment')
;; and returns nil. Measured in `emacs -Q --batch': after `(set-time-zone-rule t)'
;; `(decode-time 0)' is 1970-01-01 00:00 UTC, and after the integer 7200 it
;; is 02:00.

(test-begin "schemacs_editor_timefns_zone")

(dynamic-wind
 (lambda () #t)
 (lambda ()
   (test-equal "t is Universal Time" #f (set-time-zone-rule #t))
   (test-equal "zero seconds decode to midnight UTC"
     '(0 0 1 1 1970)
     (let ((d (decode-time 0)))
       (list (decoded-time-hour d) (decoded-time-minute d)
             (decoded-time-day d) (decoded-time-month d)
             (decoded-time-year d))))
   (test-equal "an integer offset is applied without daylight saving" 2
     (begin (set-time-zone-rule 7200)
            (decoded-time-hour (decode-time 0))))
   (test-equal "and returns nil" #f (set-time-zone-rule 7200)))
 (lambda () (set-time-zone-rule #f)))

(test-end "schemacs_editor_timefns_zone")
