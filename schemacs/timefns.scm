(define-library (schemacs timefns)
  ;; This library mirrors GNU Emacs's `src/timefns.c': the time values
  ;; and the three things asked of them so far - `current-time',
  ;; `float-time', `time-subtract' and `format-time-string', with
  ;; `time-less-p'.
  ;;
  ;; A Lisp time here is the four-element `(HIGH LOW USEC PSEC)' list the
  ;; C's `make_lisp_time' answers with, which is what `file-attributes'
  ;; carries and what `(current-time)' returns: "Emacs uses a Lisp
  ;; representation of times by default, fixed-point and with some
  ;; hacks", as `current-time-list' is true. `lisp_time_argument' is the
  ;; read half, and it takes all the forms Emacs's does - that list, a
  ;; `(TICKS . HZ)' pair, a plain number of seconds, or nil for now.
  ;;
  ;; `format-time-string' is where a Guile library is *substituted* for a
  ;; port, which is what this project asks for when the function already
  ;; exists: its body is `(srfi srfi-19)''s `date->string' - a strftime
  ;; by another spelling - over an `(ice-9 i18n)' month and day table.
  ;; That is better than a port would be, because the names are the
  ;; *locale's*: `~b' resolves through `locale-month-short', so a German
  ;; locale prints `Mär' where a table written out here would print
  ;; `Mar'. SRFI-19 spells the directives with `~' where the C spells
  ;; them with `%' and the letters are otherwise the same, so a
  ;; `%' string is rewritten to a `~' one and handed over.
  ;;
  ;; `localtime''s answer carries three things SRFI-19's date wants: the
  ;; broken-down fields, the zone's name (its last element, "+07" on
  ;; this machine) and the zone offset. The offset element is *seconds
  ;; west* of UTC - measured, -25200 on a UTC+7 machine - and SRFI-19
  ;; takes seconds east, so it is negated on the way in. `%Z' is the
  ;; name and `%z' the offset, which is how Emacs splits them.
  ;;
  ;; Not ported, and named rather than faked:
  ;;
  ;;   * the ZONE argument of `format-time-string'. Emacs's is an
  ;;     explicit zone name, a list of zone rules, t for UTC, or an
  ;;     offset in seconds; here the time is the machine's local time,
  ;;     which is what a nil ZONE means and what `ls-lisp' asks for.
  ;;   * `%g', `%G' and `%V' - the ISO week-numbering year and week,
  ;;     which SRFI-19 does not have either and which need the week
  ;;     arithmetic `%U' and `%W' get from the same place.
  ;;   * `time-add', `time-equal-p', `time-convert', `encode-time',
  ;;     `format-seconds' and the rest of the file.
  ;;
  ;; A departure worth naming: `time-subtract' answers a Lisp *time*,
  ;; as Emacs 31's does with `current-time-list' true - measured,
  ;; `(time-subtract '(27329 0 0 0) nil)' is `(0 3164 763424 551000)',
  ;; not the `(TICKS . HZ)' pair of older Emacsen. A difference and a
  ;; time are the same shape here, which is why `time-less-p' reads any
  ;; of them.

  (import
    (scheme base)
    (scheme char)
    ;; the clock, and the local-time breakdown SRFI-19's date needs
    (only (guile) ash cadddr caddr getenv gettimeofday gmtime logand localtime
          mktime setenv string-index tzset
          tm:isdst tm:gmtoff tm:hour tm:mday tm:min tm:mon
          tm:sec tm:wday tm:year tm:zone)
    ;; `encode-time`'s zone argument is a TZ string (or a fixed offset
    ;; turned into one); the process environment is the only zone this
    ;; Guile can hand `mktime`, so the value is swapped around the call.
    (only (guile) catch unsetenv)
    ;; the substituted implementation - see the comment above
    (only (srfi srfi-19) date->string make-date)
    )

  (export current-time-string
          current-time-zone
          decode-time
          current-time
          float-time
          format-time-string
          make-lisp-time
          lisp-time-arguments
          encode-time
          set-time-zone-rule
          time-equal-p
          time-less-p
          time-add
          time-subtract
          time-convert
          )

  (begin

    ;;----------------------------------------------------------------
    ;; The Lisp time
    ;;------------------------------------------------------------------

    (define (make-lisp-time seconds nanoseconds)
      ;; GNU Emacs's `make_lisp_time' (timefns.c): the four-element
      ;; `(HIGH LOW USEC PSEC)' list `current-time' answers with, where
      ;; the time is `(+ (* HIGH 65536) LOW)' seconds and the last two
      ;; are the nanoseconds split into microseconds and the rest.
      ;;--------------------------------------------------------------
      (list (ash seconds -16)
            (logand seconds #xffff)
            (quotient nanoseconds 1000)
            (* 1000 (remainder nanoseconds 1000))))

    (define (lisp-time-arguments time)
      ;; GNU Emacs's `lisp_time_argument' (timefns.c): TIME read as
      ;; `(SECONDS . PICOSECONDS)', which is the whole of what the
      ;; functions below understand by "a time" - the C reads it into a
      ;; `struct lisp_time' of ticks and a rate, and picoseconds is that
      ;; struct at the rate every form here shares.
      ;;
      ;; A proper list is the `(HIGH LOW USEC PSEC)' form, a pair that
      ;; is not a list is `(TICKS . HZ)', and a number is seconds.
      ;;--------------------------------------------------------------
      (cond
       ((not time)
        ;; `%now-arguments' answers `(SECONDS . NANOSECONDS)', the shape
        ;; `make-lisp-time' takes; the internal unit of everything below
        ;; is picoseconds, so the sub-second part is scaled by 1000.
        (let ((now (%now-arguments)))
          (cons (car now) (* 1000 (cdr now)))))
       ;; A non-integer number is seconds *and a fraction*, and the
       ;; picoseconds field is what holds the fraction - `(float-time)`
       ;; is the value `tooltip-hide-time` stores and `time-since`
       ;; subtracts. `(cons time 0)` left the fraction in the seconds
       ;; field, and the exact `floor-quotient`/`ash` arithmetic below
       ;; then raised "Wrong type argument ... -37.0".
       ((number? time)
        (if (integer? time)
            (cons (exact time) 0)
            ;; `exact` because `floor` of an inexact argument answers an
            ;; inexact integer, and the arithmetic below is the C's
            ;; integer arithmetic - `(ash 1.7e9 -16)` is a type error.
            (let* ((secs (exact (floor time)))
                   (psec (exact (round (* (- time secs) 1000000000000)))))
              (if (>= psec 1000000000000)
                  (cons (+ secs 1) (- psec 1000000000000))
                  (cons secs psec)))))
       ((pair? time)
        (if (pair? (cdr time))
            ;; `lisp_time_argument' (timefns.c:1015) reads the old-style
            ;; forms `(A B)', `(A B C)', `(A B . C)' and `(A B C D)' as
            ;; `(A * 2**16 + B + C / 10**6 + D / 10**12)' seconds.
            ;; `(A B)' is the form `tramp-time-dont-know' and
            ;; `tramp-time-doesnt-exist' use, so the two-element case is
            ;; not a corner: without it `(float-time '(-1 65535))'
            ;; raised in `caddr'.
            (let* ((high (car time))
                   (low (cadr time))
                   (tail (cddr time))
                   (usec (cond ((pair? tail) (car tail))
                               ((null? tail) 0)
                               (else tail)))
                   (psec (if (and (pair? tail) (pair? (cdr tail)))
                             (cadr tail)
                             0)))
              (cons (+ (* high 65536) low)
                    (+ (* usec 1000000) psec)))
            ;; `(TICKS . HZ)' is `TICKS / HZ' *seconds*, so the value in
            ;; picoseconds is `TICKS * 10^12 / HZ', and the two fields of
            ;; the answer are that total split - not that total taken as
            ;; the seconds, which is what this did and which is wrong by
            ;; 10^12. Measured against Emacs: `(1 . 1000000000000)' is
            ;; one picosecond there, `(float-time ...)' answering 1e-12,
            ;; and `(100 . 1)' is 100 seconds.
            (let ((ps (floor-quotient (* (car time) 1000000000000)
                                      (cdr time))))
              (cons (floor-quotient ps 1000000000000)
                    (floor-remainder ps 1000000000000)))))
       (else (error "Invalid time" time))))

    (define (%now-arguments)
      ;; The clock as `(SECONDS . NANOSECONDS)', which is what
      ;; `make-lisp-time' takes (timefns.c's `struct timespec'): the
      ;; system call answers microseconds, so the sub-second part is
      ;; multiplied by 1000.  It used to multiply by 1,000,000, giving
      ;; `make-lisp-time' picoseconds where it expected nanoseconds -
      ;; `(current-time)' then reported a microsecond field a thousand
      ;; times too large, and `(time-since (current-time))' came back
      ;; up to a second negative.
      ;;--------------------------------------------------------------
      (let ((now (gettimeofday)))
        (cons (car now) (* 1000 (cdr now)))))

    (define (current-time-string . rest)
      ;; GNU Emacs's `current-time-string' (timefns.c): "Return the current
      ;; local time, as a human-readable string. ... The format is `Sun Sep
      ;; 16 01:03:52 1973'."
      ;;
      ;; The C writes the English weekday and month names from its own
      ;; tables rather than calling `ctime', so that a year outside
      ;; ctime's range cannot dump core; that is copied here, names and
      ;; all, rather than going through `strftime', whose names are the
      ;; locale's. The C's two optional arguments (SPECIFIED-TIME and
      ;; ZONE) are not taken - nothing here asks for a time other than
      ;; now.
      ;;--------------------------------------------------------------
      (let* ((tm (localtime (car (gettimeofday))))
             (two (lambda (n)
                    (let ((text (number->string n)))
                      (if (< (string-length text) 2)
                          (string-append "0" text)
                          text)))))
        (string-append
         (vector-ref '#("Sun" "Mon" "Tue" "Wed" "Thu" "Fri" "Sat")
                     (tm:wday tm))
         " "
         (vector-ref '#("Jan" "Feb" "Mar" "Apr" "May" "Jun"
                        "Jul" "Aug" "Sep" "Oct" "Nov" "Dec")
                     (tm:mon tm))
         ;; `%3d': the day of the month in three columns
         ;; the C's `%3d': the day of the month in *three* columns, so
         ;; the fourth is "Oct  4" and not "Oct 4"
         (let ((day (number->string (tm:mday tm))))
           (if (< (string-length day) 3)
               (string-append (make-string (- 3 (string-length day)) #\space) day)
               day))
         " "
         (two (tm:hour tm)) ":" (two (tm:min tm)) ":" (two (tm:sec tm))
         " "
         (number->string (+ 1900 (tm:year tm))))))

    (define (%decode-time-dst isdst)
      ;; Emacs's DST member: `t' when daylight saving is in effect, nil
      ;; when not, -1 when unknown (`timefns.c''s decoder of
      ;; `tm_isdst').  Guile's `tm:isdst' is the C's -1/0/1 integer.
      ;;--------------------------------------------------------------
      (cond ((< isdst 0) -1)
            ((> isdst 0) #t)
            (else #f)))

    (define (decode-time . rest)
      ;; GNU Emacs's `decode-time' (`timefns.c:1508'): "Decode a
      ;; timestamp into (SEC MINUTE HOUR DAY MONTH YEAR DOW DST
      ;; UTCOFF)." TIME nil is now, as `lisp-time-argument' reads it;
      ;; ZONE nil is local time, `t' is Universal Time, and an integer
      ;; is a UTC offset in seconds applied without daylight saving.
      ;;
      ;; ZONE accepts nil, `t', an integer offset and the `(OFFSET
      ;; NAME)' list `current-time-zone' answers (its offset is used;
      ;; the name is `format-time-string's business). Not carried: a
      ;; ZONE that is a string (a TZ environment-variable value) -
      ;; Guile's `localtime' reads TZ at the call and offers no
      ;; per-call zone, so a string would mean setting the process's
      ;; environment for the duration - and FORM `t', whose SEC would
      ;; be a (TICKS . HZ) timestamp where this answers an integer
      ;; (both forms are the same instant, and the one reader in the
      ;; tree calls `time-convert' on it).
      ;;--------------------------------------------------------------
      (let* ((time (if (pair? rest) (car rest) #f))
             (zone (if (and (pair? rest) (pair? (cdr rest))) (cadr rest) #f))
             (t (lisp-time-arguments time))
             (secs (car t)))
        (cond
         ((not zone)
          (let ((tm (localtime secs)))
            (list (tm:sec tm) (tm:min tm) (tm:hour tm)
                  (tm:mday tm) (+ 1 (tm:mon tm)) (+ 1900 (tm:year tm))
                  (tm:wday tm) (%decode-time-dst (tm:isdst tm))
                  ;; **Guile's `tm:gmtoff' has the sign of Emacs's
                  ;; backwards** - measured, a "+07" zone answers
                  ;; -25200 where Emacs's decode-time answers 25200 -
                  ;; so it is negated here.
                  (- (tm:gmtoff tm)))))
         ((eq? zone #t)
          (let ((tm (gmtime secs)))
            (list (tm:sec tm) (tm:min tm) (tm:hour tm)
                  (tm:mday tm) (+ 1 (tm:mon tm)) (+ 1900 (tm:year tm))
                  (tm:wday tm) #f 0)))
         ((or (integer? zone)
              (and (pair? zone) (integer? (car zone)) (pair? (cdr zone))))
          (let* ((off (if (pair? zone) (car zone) zone))
                 (tm (gmtime (+ secs off))))
            (list (tm:sec tm) (tm:min tm) (tm:hour tm)
                  (tm:mday tm) (+ 1 (tm:mon tm)) (+ 1900 (tm:year tm))
                  (tm:wday tm) #f off)))
         (else
          (error "decode-time: unsupported zone ~s" zone)))))

    ;;----------------------------------------------------------------
    ;; `encode-time' - `timefns.c:1662'
    ;;
    ;; `mktime' is Guile's, and it reads the process's TZ; Emacs hands
    ;; `mktime_z' a `timezone_t` made by `tzlookup'. The only zone this
    ;; Guile can give `mktime' is the environment's, so a ZONE is
    ;; swapped in with `setenv' around the one call. **That is
    ;; process-global**, so two threads encoding in different zones at
    ;; once would race; Emacs has no such shared state. A named
    ;; departure (`decode-time' documents the same wall for its ZONE).
    ;;----------------------------------------------------------------

    (define (%tm-member value offset)
      ;; `check_tm_member` (`timefns.c:1641`): "Return OBJ - OFFSET,
      ;; checking that OBJ is a valid integer and that the result is
      ;; representable as an int." A nil SIGNALS - it is not defaulted.
      ;;--------------------------------------------------------------
      (unless (integer? value)
        (error "Wrong type argument: fixnump, ~a" value))
      (- value offset))

    (define (%tz-string zone)
      ;; `tzlookup` (`timefns.c:240`): nil is the local zone, `t' and 0
      ;; are "UTC0", `wall' is the system wall clock (the local zone
      ;; here - there is no other clock), a string is the TZ value
      ;; itself, and an integer or a `current-time-zone' list is a
      ;; fixed offset. Emacs turns an offset into a POSIX TZ string;
      ;; under "UTC0" the same instant is `components - offset`, which
      ;; `encode-time' below applies. Answer `(TZ-FOR-SWAP . OFFSET)',
      ;; with TZ-FOR-SWAP nil for the process's own zone.
      ;;--------------------------------------------------------------
      (cond ((not zone) (cons #f 0))
            ((eq? zone #t) (cons "UTC0" 0))
            ((eq? zone 'wall) (cons #f 0))
            ((string? zone) (cons zone 0))
            ((integer? zone) (cons "UTC0" zone))
            ((and (pair? zone) (integer? (car zone)))
             (cons "UTC0" (car zone)))
            (else
             ;; `invalid_time_zone_specification` (`timefns.c:317`).
             (error "Invalid time zone specification: ~s" zone))))

    (define (%mktime-in-zone tm tz)
      ;; The one `mktime', under TZ when there is one to swap in.
      ;; `mktime' calls `tzset' itself in glibc; the explicit call is
      ;; what makes an invalid string fall back the way `tzalloc' would.
      ;; A range error from the C slot sizes is Emacs's `time_overflow'
      ;; ("Specified time is not representable").
      ;;--------------------------------------------------------------
      (if (not tz)
          (guard (e (#t (error "Specified time is not representable")))
            (mktime tm))
          (let ((old (getenv "TZ")))
            (dynamic-wind
              (lambda () (setenv "TZ" tz) (tzset))
              (lambda ()
                (guard (e (#t (error "Specified time is not representable")))
                  (mktime tm)))
              (lambda ()
                (if old
                    (setenv "TZ" old)
                    (unsetenv "TZ"))
                (tzset))))))

    (define (%tz-rule-string zone)
      ;; `tzlookup`'s `settz` string (`timefns.c:240`), which is *not*
      ;; the one `%tz-string' builds: `set-time-zone-rule` hands the C
      ;; library a TZ rule, so a fixed offset is spelled
      ;; `<+HHMM>-HH:MM:SS` (POSIX's sign is the reverse of the
      ;; offset's), where `encode-time` keeps "UTC0" and applies the
      ;; offset itself.
      ;;--------------------------------------------------------------
      (define (hms seconds)
        (list (quotient seconds 3600)
              (quotient (remainder seconds 3600) 60)
              (remainder seconds 60)))
      (let ((offset (if (pair? zone) (car zone) zone)))
        (if (and (pair? zone) (car zone) (pair? (cdr zone)))
            (let* ((abbr (cadr zone))
                   (parts (hms (abs offset)))
                   (h (car parts)) (m (cadr parts)) (s (caddr parts)))
              (string-append "<" (if (string? abbr) abbr "") ">"
                             (if (< offset 0) "+" "-")
                             (number->string h) ":"
                             (if (< m 10) "0" "") (number->string m) ":"
                             (if (< s 10) "0" "") (number->string s)))
            (let* ((parts (hms (abs offset)))
                   (h (car parts)) (m (cadr parts)) (s (caddr parts))
                   (pad2 (lambda (n) (if (< n 10)
                                         (string-append "0" (number->string n))
                                         (number->string n))))
                   (digits (string-append (pad2 h)
                                          (if (or (not (= m 0)) (not (= s 0)))
                                              (string-append
                                               (pad2 m)
                                               (if (not (= s 0)) (pad2 s) ""))
                                              ""))))
              (string-append "<" (if (< offset 0) "-" "+") digits ">"
                             (if (< offset 0) "+" "-")
                             (number->string h) ":"
                             (if (< m 10) "0" "") (number->string m) ":"
                             (if (< s 10) "0" "") (number->string s))))))

    (define (set-time-zone-rule tz)
      ;; GNU Emacs's `set-time-zone-rule` (`timefns.c:1967`): "Set the
      ;; Emacs local time zone using TZ, a string specifying a time zone
      ;; rule. If TZ is nil or `wall', use system wall clock time ...
      ;; If TZ is t, use Universal Time." It changes only the C
      ;; library's environment, not `process-environment` - the C says
      ;; so in its own docstring - which is why this `setenv`s and does
      ;; not touch `(schemacs env)`'s list; `tzset` is what makes the
      ;; new rule take effect for the next `localtime`.
      ;;--------------------------------------------------------------
      (cond ((or (not tz) (eq? tz 'wall)) (unsetenv "TZ"))
            ((eq? tz #t) (setenv "TZ" "UTC0"))
            ((and (integer? tz) (= tz 0)) (setenv "TZ" "UTC0"))
            ((or (integer? tz) (and (pair? tz) (integer? (car tz))))
             (setenv "TZ" (%tz-rule-string tz)))
            ((string? tz) (setenv "TZ" tz))
            (else
             (error "Invalid time zone specification: ~s" tz)))
      (tzset)
      #f)

    (define (encode-time time . rest)
      "Convert TIME to a timestamp.
TIME is a list (SECOND MINUTE HOUR DAY MONTH YEAR IGNORED DST ZONE)
in the style of `decode-time', so that (encode-time (decode-time ...)) works.
ZONE can be nil for Emacs local time, t for Universal Time, or an
integer UTC offset applied without consideration for daylight
saving time.

The answer is this tree's `current-time' shape (a four-element
(HIGH LOW USEC PSEC) list), where Emacs 31.1 with `current-time-list'
non-nil answers (HIGH LOW); both forms are the same instant."
      ;; `timefns.c:1692`'s two calling conventions: one TIME list, or
      ;; six or more arguments with the *last* one as ZONE.
      ;;--------------------------------------------------------------
      (let* ((args (cons time rest))
             (n (length args))
             (sec #f) (min #f) (hour #f) (day #f)
             (month #f) (year #f) (dst #f) (zone #f))
        (if (= n 1)
            (let ((lst time))
              (unless (and (list? lst) (>= (length lst) 6))
                (error "Wrong number of arguments: encode-time, ~a" n))
              (set! sec (list-ref lst 0))
              (set! min (list-ref lst 1))
              (set! hour (list-ref lst 2))
              (set! day (list-ref lst 3))
              (set! month (list-ref lst 4))
              (set! year (list-ref lst 5))
              ;; "a nil is sentinel for unknown DST"
              (set! dst (if (>= (length lst) 8) (list-ref lst 7) -1))
              (set! zone (if (>= (length lst) 9) (list-ref lst 8) #f)))
            (if (< n 6)
                (error "Wrong number of arguments: encode-time, ~a" n)
                (begin
                  (set! sec time)
                  (set! min (list-ref rest 0))
                  (set! hour (list-ref rest 1))
                  (set! day (list-ref rest 2))
                  (set! month (list-ref rest 3))
                  (set! year (list-ref rest 4))
                  (set! dst -1)
                  (set! zone (if (> n 6) (list-ref args (- n 1)) #f)))))
        (let* ((t (lisp-time-arguments sec))
               (seconds (car t))
               (psec (cdr t))
               (tz (let ((p (%tz-string zone))) (car p)))
               (offset (let ((p (%tz-string zone))) (cdr p)))
               ;; "If ZONE specifies a time zone with daylight-saving
               ;; transitions, DST is t ..., nil ..., and -1 to cause
               ;; the flag to be guessed." Only a named zone has that
               ;; choice; a fixed offset leaves `tm_isdst' at -1.
               (isdst (cond ((or (integer? zone)
                                 (and (pair? zone) (integer? (car zone))))
                             -1)
                            ((eq? dst #t) 1)
                            ((not dst) 0)
                            (else -1)))
               (tm (vector seconds
                           (%tm-member min 0)
                           (%tm-member hour 0)
                           (%tm-member day 0)
                           (%tm-member month 1)
                           (%tm-member year 1900)
                           -1 0 isdst 0 "UTC"))
               (value (+ (car (%mktime-in-zone tm tz)) (* -1 offset))))
          ;; The returned tm must have been filled (`tm.tm_wday < 0'
          ;; was a failure, `timefns.c:1767').
          (if (zero? psec)
              (make-lisp-time value 0)
              (cons (+ (* value 1000000000000) psec) 1000000000000)))))

    (define (current-time)
      ;; GNU Emacs's `current-time': "Return the current time, as the
      ;; number of seconds since 1970-01-01 00:00:00."
      ;;--------------------------------------------------------------
      (let ((now (%now-arguments)))
        (make-lisp-time (car now) (cdr now))))

    (define (current-time-zone . rest)
      ;; GNU Emacs's `current-time-zone' (`timefns.c'): "(OFFSET NAME)",
      ;; the local time zone's offset in seconds east of UTC and its
      ;; name, for optional TIME (default now). The C's
      ;; `emacs_localtime_rz' and `tm_gmtoff'; Guile's `tm:gmtoff' is
      ;; seconds *west* of UTC, hence the sign, as `decode-time` already
      ;; notes. The name is Guile's `tm:zone` - "+07" here, where the C
      ;; may answer "CST" and the like from the tz database's
      ;; abbreviation.
      ;;--------------------------------------------------------------
      (let* ((time (if (pair? rest) (car rest) (current-time)))
             (seconds (time-convert time 'integer))
             (tm (localtime seconds)))
        (list (- (tm:gmtoff tm)) (tm:zone tm))))

    (define (time-convert time . form-args)
      ;; GNU Emacs's `time-convert' (`timefns.c:1783'): "Convert TIME
      ;; value to a Lisp timestamp of the given FORM. Truncate the
      ;; returned value toward minus infinity."
      ;;
      ;; The four arms are `integer', `list', a positive integer and
      ;; `t'; the C's default with no FORM is `c->t' when
      ;; `current-time-list' is nil, which is Emacs 31's default. All of
      ;; them are computed from the `(SECONDS . PICOSECONDS)' pair
      ;; `lisp-time-arguments' answers, since a difference and a time
      ;; are the same shape here.
      ;;--------------------------------------------------------------
      (let* ((t (lisp-time-arguments time))
             (secs (car t))
             (psec (cdr t))
             (form (if (pair? form-args) (car form-args) #t)))
        (cond
         ((eq? form 'integer)
          ;; `ticks_hz_seconds': floor of the time in seconds.
          (floor (/ (+ (* secs 1000000000000) psec) 1000000000000)))
         ((eq? form 'list)
          ;; `ticks_hz_list4'.
          (make-lisp-time secs (quotient psec 1000)))
         ((eq? form #t)
          ;; `(TICKS . PHZ)': "a suitable clock frequency in ticks per
          ;; second". Emacs answers `(0 . 1)` for a whole second - the
          ;; lowest frequency that is exact - and a power of two for a
          ;; float; here an exact whole second is `(SECS . 1)` too, and
          ;; a sub-second part is picoseconds at 10^12. (The port had
          ;; `ps/1000` with HZ 1000, a thousand times too small;
          ;; `decoded-time-add`'s seconds arithmetic is what found it.)
          (if (zero? psec)
              (cons secs 1)
              (cons (+ (* secs 1000000000000) psec) 1000000000000)))
         ((integer? form)
          ;; `(TICKS . FORM)'.
          (cons (floor (/ (* (+ (* secs 1000000000000) psec) form)
                          1000000000000))
                form))
         (else (error "Invalid time form: ~a" form)))))

    (define (float-time . rest)
      ;; GNU Emacs's `float-time': "Convert TIME to a floating-point
      ;; number of seconds since the epoch. If TIME is nil, use the
      ;; current time."
      ;;--------------------------------------------------------------
      (let ((t (lisp-time-arguments (if (pair? rest) (car rest) #f))))
        (+ (inexact (car t)) (/ (inexact (cdr t)) 1000000000000.0))))

    (define (time-less-p a b)
      ;; GNU Emacs's `time-less-p' (timefns.c): "Return non-nil if time
      ;; value A is less than time value B." Either may be a time, a
      ;; difference or a plain number of seconds, which is what
      ;; `lisp_time_argument' is for.
      ;;--------------------------------------------------------------
      (let ((ta (lisp-time-arguments a))
            (tb (lisp-time-arguments b)))
        (if (= (car ta) (car tb))
            (< (cdr ta) (cdr tb))
            (< (car ta) (car tb)))))

    (define (time-equal-p a b)
      ;; GNU Emacs's `time-equal-p' (timefns.c:1296): "Return non-nil if
      ;; A and B are equal time values."
      ;;
      ;; The C is `NILP (a) == NILP (b) && time_cmp (a, b) == 0', and the
      ;; nil test is first for a reason worth keeping: nil means "the
      ;; current time" to every other reader here, so leaving this to the
      ;; comparison alone would make `(time-equal-p nil NOW)' true, where
      ;; the C answers nil for a nil against anything but a nil.
      ;;--------------------------------------------------------------
      (cond ((and (not a) (not b)) #t)
            ((or (not a) (not b)) #f)
            (else
             (let ((ta (lisp-time-arguments a))
                   (tb (lisp-time-arguments b)))
               (and (= (car ta) (car tb)) (= (cdr ta) (cdr tb)))))))

    (define (%time-arith a b subtract?)
      ;; GNU Emacs's `time_arith' (`timefns.c:1170'), the one body
      ;; `time-add' and `time-subtract' share: read both times as
      ;; `(SECONDS . PICOSECONDS)', add or subtract, and split the answer
      ;; back into the four-element form.
      ;;
      ;; The answer comes back through the C's `ticks_hz_list4', not
      ;; through `make_lisp_time', and the two split the sub-second part
      ;; *differently*: `make_lisp_time' answers `(USEC PSEC)' as
      ;; `(ns / 1000, ns % 1000 * 1000)', where `ticks_hz_list4' takes
      ;; the low twelve digits of the value as *picoseconds* and answers
      ;; their high six and low six. Measured on the same pair, Emacs
      ;; gives `(0 65532 999996 999997)' where the other split would
      ;; give `(0 65532 999996 997000)' - so the whole computation is
      ;; done in picoseconds, which is where the twelve digits are.
      ;;--------------------------------------------------------------
      ;; **A time made of two exact integers is an integer again.**
      ;; `time_arith` returns `ticks` alone when the sum's resolution is
      ;; one second (`timefns.c:1215`), which for two integer inputs it
      ;; always is: measured, `(time-add 1 2)` is `3` in Emacs 31.1.
      ;; A float's form is a separate departure, named in the comment
      ;; below.
      (if (and (number? a) (exact? a) (integer? a)
               (number? b) (exact? b) (integer? b))
          (if subtract? (- a b) (+ a b))
      (let* ((ta (lisp-time-arguments a))
             (tb (lisp-time-arguments b))
             (ea (+ (* (car ta) 1000000000000) (cdr ta)))
             (eb (+ (* (car tb) 1000000000000) (cdr tb)))
             (total (if subtract? (- ea eb) (+ ea eb))))
        ;; `floor-' and not a plain quotient, so that a time before the
        ;; epoch borrows the way the C's normalisation does
        (let* ((secs (floor-quotient total 1000000000000))
               (rem (floor-remainder total 1000000000000)))
          ;; `time_arith` answers `ticks` alone when the sum's
          ;; resolution is one second (`timefns.c:1215`); two integral
          ;; inputs (a decoded time's fields are whole seconds) are
          ;; that case, and Emacs's `(time-add 1 2)` is 3.
          (if (and (= 0 rem) (= 0 (cdr ta)) (= 0 (cdr tb)))
              secs
              (list (ash secs -16)
                    (logand secs #xffff)
                    (quotient rem 1000000)
                    (remainder rem 1000000)))))))

    (define (time-subtract a . rest)
      ;; GNU Emacs's `time-subtract' (`timefns.c:1234'): "Return the
      ;; difference between two time values A and B, as a time value.
      ;; ... For example, nil stands for the current time."
      ;;--------------------------------------------------------------
      (%time-arith a (if (pair? rest) (car rest) #f) #t))

    (define (time-add a b)
      ;; GNU Emacs's `time-add' (`timefns.c:1225'): "Return the sum of
      ;; two time values A and B, as a time value. ... For example, nil
      ;; stands for the current time."
      ;;--------------------------------------------------------------
      (%time-arith a b #f))

    ;;----------------------------------------------------------------
    ;; Formatting
    ;;------------------------------------------------------------------

    (define %srfi-19-directives
      ;; The directives `(srfi srfi-19)''s `date->string' has, which are
      ;; the C's strftime's with the letters unchanged and `~' for `%'.
      ;; Read off its own table rather than guessed.
      "12345ABDHIMNSTUVWXYZabcdefhjklmnprstuwxyz")

    (define (%zone-offset-name offset)
      ;; The zone *name* `format-time-string' prints for an integer
      ;; offset: Emacs answers "GMT" for zero, "+01" for a whole hour,
      ;; "+0130" otherwise (measured).
      ;;--------------------------------------------------------------
      (if (zero? offset)
          "GMT"
          (let* ((sign (if (< offset 0) "-" "+"))
                 (a (abs offset))
                 (h (quotient a 3600))
                 (m (quotient (modulo a 3600) 60))
                 (two (lambda (n) (if (< n 10)
                                      (string-append "0" (number->string n))
                                      (number->string n)))))
            (if (zero? m)
                (string-append sign (two h))
                (string-append sign (two h) (two m))))))

    (define (%zone-hhmm offset)
      ;; `%z': sign and HHMM, as the C writes `tm_gmtoff' (zero is
      ;; "+0000"; SRFI-19's `~z' answers the ISO "Z" for zero, which
      ;; Emacs does not).
      ;;--------------------------------------------------------------
      (let* ((sign (if (< offset 0) "-" "+"))
             (a (abs offset))
             (h (quotient a 3600))
             (m (quotient (modulo a 3600) 60))
             (two (lambda (n) (if (< n 10)
                                  (string-append "0" (number->string n))
                                  (number->string n)))))
        (string-append sign (two h) (two m))))

    (define (format-time-string format . rest)
      ;; GNU Emacs's `format-time-string' (timefns.c): "Format a time
      ;; value as a string. ... The first argument is a format control
      ;; string, and the function copies it to the output, replacing `%'
      ;; specifications with fields of TIME as it goes."
      ;;
      ;; ZONE is Emacs's: nil is local time, `t' Universal Time, an
      ;; integer a UTC offset in seconds, and the `(OFFSET NAME)' list
      ;; `current-time-zone' answers - `decode-time' decodes all four.
      ;; `%Z' is the *name* (the list's, an offset's own spelling, or
      ;; the local zone's abbreviation), where SRFI-19 would print the
      ;; numeric offset.
      ;;--------------------------------------------------------------
      (let* ((time (if (pair? rest) (car rest) #f))
             (zone (if (and (pair? rest) (pair? (cdr rest))) (cadr rest) #f))
             (args (lisp-time-arguments time))
             (dec (decode-time time zone))
             (sec (list-ref dec 0))
             (min (list-ref dec 1))
             (hour (list-ref dec 2))
             (mday (list-ref dec 3))
             (month (list-ref dec 4))
             (year (list-ref dec 5))
             (off (list-ref dec 8))
             (nsec (quotient (cdr args) 1000))
             (name
              (cond ((and (pair? zone) (pair? (cdr zone))) (cadr zone))
                    ((and zone (integer? zone)) (%zone-offset-name zone))
                    ((pair? zone) (%zone-offset-name (car zone)))
                    ((eq? zone #t) "GMT")
                    (else (vector-ref (localtime (car args)) 10)))))
        (date->string (make-date nsec
                                      sec min hour mday month year off)
                      (%format-time-directives format year month hour name off
                                               nsec))))

    (define (%format-time-directives format year month hour zone-name offset nsec)
      ;; FORMAT with its `%' directives spelled as SRFI-19's `~' ones.
      ;;
      ;; Four of the C's directives are not SRFI-19's and are written
      ;; out here: `%C' is the century, `%P' is the morning/afternoon in
      ;; lower case where `%p' is in upper, `%F' is `%Y-%m-%d', `%q' is
      ;; the quarter of the year, and `%Z' is the zone's *name* - which
      ;; SRFI-19 spells as the numeric offset instead. None of the text
      ;; written in is a `~', so putting it into the string SRFI-19 is
      ;; about to read cannot be mistaken for a directive.
      ;;
      ;; "an unknown directive stands for itself" - measured: Emacs
      ;; answers "%Q" for "%Q".
      ;;--------------------------------------------------------------
      (let ()
        (let loop ((i 0) (acc ""))
          (if (>= i (string-length format))
              acc
              (let ((c (string-ref format i)))
                (if (and (char=? c #\%)
                         (< (+ i 1) (string-length format)))
                    (let* ((j (+ i 1))
                           (k (let advance ((k j))
                                (if (and (< k (string-length format))
                                         (char-numeric? (string-ref format k)))
                                    (advance (+ k 1))
                                    k)))
                           (width (if (> k j)
                                      (string->number (substring format j k))
                                      #f))
                           (d (and (< k (string-length format))
                                   (string-ref format k))))
                      ;; `%N', `%6N', `%3N', ... : the nanoseconds,
                      ;; truncated to WIDTH digits (9 when no width) or
                      ;; left-padded to WIDTH when wider.
                      (if (and d (char=? d #\N))
                          (let* ((digits (number->string nsec))
                                 (digits (string-append
                                          (make-string
                                           (max 0 (- 9 (string-length digits)))
                                           #\0)
                                          digits))
                                 (w (or width 9))
                                 (piece (if (<= w 9)
                                            (substring digits 0 w)
                                            (string-append
                                             (make-string (- w 9) #\0)
                                             digits))))
                            (loop (+ k 1) (string-append acc piece)))
                          (let ((d (string-ref format j)))
                            (loop (+ i 2)
                                  (string-append
                                   acc
                                   (cond
                                    ;; a literal `%' - written in as itself,
                                    ;; because SRFI-19 reads `~' and not `%',
                                    ;; so there is nothing to escape
                                    ((char=? d #\%) "%")
                                    ((char=? d #\C)
                                     (let ((n (number->string (quotient year 100))))
                                       (if (< (string-length n) 2)
                                           (string-append "0" n)
                                           n)))
                                    ((char=? d #\P) (if (< hour 12) "am" "pm"))
                                    ((char=? d #\F) "~Y-~m-~d")
                                    ((char=? d #\q)
                                     (number->string (+ 1 (quotient (- month 1) 3))))
                                    ((char=? d #\Z) zone-name)
                                    ((char=? d #\z) (%zone-hhmm offset))
                                    ((string-index %srfi-19-directives d)
                                     (string #\~ d))
                                    ;; "an unknown directive stands for
                                    ;; itself", as the C's copy loop leaves it
                                    (else (string #\% d))))))))
                    (loop (+ i 1) (string-append acc (string c)))))))))
    ))