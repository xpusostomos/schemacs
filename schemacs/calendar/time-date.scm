(define-library (schemacs calendar time-date)
  ;; GNU Emacs's `lisp/calendar/time-date.el'.
  ;;
  ;; **Only `format-seconds` is carried.**  It is the one function in the
  ;; file this tree has a caller for - `compilation-handle-exit`'s
  ;; status message - and the rest of the file is date arithmetic
  ;; (`time-to-days`, `date-to-time`, `seconds-to-string`, ...) with no
  ;; caller here yet.  The time primitives it stands on are
  ;; `(schemacs timefns)`'s, which is `src/timefns.c`'s port.
  ;;
  ;; `format-seconds`' contract is Emacs 31.1's, measured first: a
  ;; lower-case specifier is the bare number, an upper-case one adds the
  ;; unit name ("5 seconds"), `%z` drops leading zero units, `%x` drops
  ;; trailing ones, `%,1s` gives one decimal, `%.2S` zero-pads, and `%%`
  ;; is a literal percent sign.

  (import
    (scheme base)
    (scheme char)
    (only (schemacs editfns) format)
    (only (schemacs search) string-match match-beginning match-end
          match-string replace-match)
    (only (schemacs fns) concat nth string-equal)
    (only (schemacs subr) replace-regexp-in-string string-replace string-trim)
    (only (schemacs casefiddle) downcase)
    (only (schemacs buffer) *case-fold-search*)
    (only (schemacs timefns) current-time time-less-p time-subtract
          time-convert time-add time-equal-p float-time encode-time
          decode-time)
    (only (guile) quotient remainder floor-quotient)
    ;; `decoded-time`'s accessors are `simple.el`'s (`cl-defstruct`'s
    ;; `nth` wrappers), and `setf` on them is `gv`'s.
    (only (schemacs simple) decoded-time-second decoded-time-minute
          decoded-time-hour decoded-time-day decoded-time-month
          decoded-time-year decoded-time-weekday decoded-time-dst
          decoded-time-zone)
    (only (schemacs core gv) setf incf decf)
    (only (schemacs fns) copy-sequence)
    (only (schemacs data) mod))

  (export with-decoded-time-value encode-time-value date-to-time
          seconds-to-time days-to-time time-since date-to-day
          days-between date-leap-year-p time-date--day-in-year
          time-to-day-in-year time-to-days time-to-number-of-days
          safe-date-to-time format-seconds seconds-to-string
          date-days-in-month date-ordinal-to-time decoded-time-add
          decoded-time--alter-month decoded-time--alter-day
          decoded-time--alter-second make-decoded-time
          decoded-time-set-defaults decoded-time-period
          *parse-time-string-function*)

  (begin



    (define *parse-time-string-function*
      ;; `(autoload 'parse-time-string "parse-time")` (`time-date.el:144'):
      ;; `parse-time` is a library *above* this one (it requires
      ;; `iso8601`, which requires this file), so the dependency is a
      ;; seam here, installed by `parse-time.scm` as it loads.
      (make-parameter
       (lambda (string . rest)
         (error "parse-time-string is not ported (lisp/calendar/parse-time.el)"))))

    (define (encode-time-value high low micro pico . rest)
      "Encode HIGH, LOW, MICRO, and PICO into a time value of type TYPE.
Type 0 is the cons cell (HIGH . LOW), type 1 is the list (HIGH LOW),
type 2 is (HIGH LOW MICRO), and type 3 is (HIGH LOW MICRO PICO).

For backward compatibility, if only four arguments are given,
it is assumed that PICO was omitted and should be treated as zero."
      ;; `time-date.el:125'. Obsolete since 25.1 in Emacs and carried
      ;; whole: four arguments means TYPE is PICO.
      ;;--------------------------------------------------------------
      (let ((type (if (pair? rest) (car rest) #f)))
        (when (not type)
          (set! type pico)
          (set! pico 0))
        (cond
         ((eq? type 0) (cons high low))
         ((eq? type 1) (list high low))
         ((eq? type 2) (list high low micro))
         ((eq? type 3) (list high low micro pico))
         (else #f))))

    (define (date-to-time date)
      "Parse a string DATE that represents a date-time and return a time value.
DATE should be in one of the forms recognized by `parse-time-string'.
If DATE lacks time zone information, local time is assumed."
      ;; `time-date.el:148'. The `condition-case' re-raises
      ;; "Specified time is not representable" unchanged and wraps every
      ;; other error as "Invalid date: DATE"; this tree has one error
      ;; condition, so the test is the message.
      ;;--------------------------------------------------------------
      (guard (e (#t
                 (if (and (error-object? e)
                          (string=? (error-object-message e)
                                    "Specified time is not representable"))
                     (raise e)
                     (error "Invalid date: ~a" date))))
        ;; Parse DATE. If it contains a year, use defaults for other
        ;; components.
        (let ((parsed ((*parse-time-string-function*) date)))
          (when (decoded-time-year parsed)
            (decoded-time-set-defaults parsed))
          (encode-time parsed))))

    (define (seconds-to-time seconds)
      "Convert SECONDS to a proper time, like `current-time' would."
      ;; `time-date.el:171'.
      (time-convert seconds 'list))

    (define (days-to-time days)
      "Convert Emacs-epoch DAYS into a time value.
Note that this does not use the same epoch as `time-to-days'; you
must subtract (time-to-days 0) first to convert, and may get nil
if the result is before the start."
      ;; `time-date.el:177'. "Traditionally, this returned a two-element
      ;; list if DAYS was an integer. Keep that tradition if
      ;; time-convert outputs timestamps in list form." This tree's
      ;; `time-convert` answers the four-element list, so an integer
      ;; DAYS answers its first two fields - which is what
      ;; `lisp-time-arguments` reads as the same instant.
      ;;--------------------------------------------------------------
      (let ((time (time-convert (* 86400 days) 'list)))
        (if (and (integer? days) (pair? (cdr time)))
            (list (car time) (cadr time))
            time)))

    (define (time-since time)
      "Return the time elapsed since TIME.
TIME should be either a time value or a date-time string."
      ;; `time-date.el:193'. **Placement**: this lived in `timefns.scm`
      ;; until `date-to-time` existed there was no string arm to write;
      ;; it is `time-date.el`'s function, and it is here now that the
      ;; parser it needs is below it.
      ;;--------------------------------------------------------------
      (when (string? time)
        (set! time (date-to-time time)))
      (time-subtract #f time))

    (define (date-to-day date)
      "Return the absolute date of DATE, a date-time string.
The absolute date is the number of days elapsed since the imaginary
Gregorian date Sunday, December 31, 1 BC."
      (time-to-days (date-to-time date)))

    (define (days-between date1 date2)
      "Return the number of days between DATE1 and DATE2.
DATE1 and DATE2 should be date-time strings."
      (- (date-to-day date1) (date-to-day date2)))

    (define (date-leap-year-p year)
      "Return t if YEAR is a leap year."
      (or (and (= 0 (remainder year 4))
               (not (= 0 (remainder year 100))))
          (= 0 (remainder year 400))))

    (define (time-date--day-in-year tim)
      "Return the day number within the year corresponding to the decoded time TIM."
      (let* ((month (decoded-time-month tim))
             (day (decoded-time-day tim))
             (year (decoded-time-year tim))
             (day-of-year (+ day (* 31 (- month 1)))))
        (when (> month 2)
          (set! day-of-year (- day-of-year (quotient (+ 23 (* 4 month)) 10)))
          (when (date-leap-year-p year)
            (set! day-of-year (+ day-of-year 1))))
        day-of-year))

    (define (time-to-day-in-year time)
      "Return the day number within the year corresponding to TIME."
      (time-date--day-in-year (decode-time time)))

    (define (time-to-days time)
      "The absolute pseudo-Gregorian date for TIME, a time value.
The absolute date is the number of days elapsed since the imaginary
Gregorian date Sunday, December 31, 1 BC."
      (let* ((tim (decode-time time))
             (year (decoded-time-year tim)))
        (+ (time-date--day-in-year tim)     ; Days this year
           (* 365 (- year 1))               ; + Days in prior years
           (quotient (- year 1) 4)          ; + Julian leap years
           (- (quotient (- year 1) 100))    ; - century years
           (quotient (- year 1) 400))))     ; + Gregorian leap years

    (define (time-to-number-of-days time)
      "Return the number of days represented by TIME.
Returns a floating point number."
      (/ (float-time time) (* 60 60 24)))

    (define (safe-date-to-time date)
      "Parse a string DATE that represents a date-time and return a time value.
If DATE is malformed, return a time value of zero."
      (guard (e (#t 0))
        (date-to-time date)))

    (define (format-seconds string seconds)
      "Use format control STRING to format the time value SECONDS.
The valid format specifiers are:
%y is the number of (365-day) years.
%d is the number of days.
%h is the number of hours.
%m is the number of minutes.
%s is the number of seconds.
%z is a non-printing control flag (see below).
%% is a literal \"%\".

Upper-case specifiers are followed by the unit-name (e.g. \"years\").
Lower-case specifiers return only the unit.

\"%\" may be followed by a number specifying a width, with an
optional leading \".\" for zero-padding.  For example, \"%.3Y\" will
return something of the form \"001 year\".

The \"%s\" spec takes an additional optional parameter,
introduced by the \",\" character, to say how many decimals to
use.  \"%,1s\" means \"use one decimal\".

The \"%z\" specifier does not print anything.  When it is used, specifiers
must be given in order of decreasing size.  To the left of \"%z\", nothing
is output until the first non-zero unit is encountered.

The \"%x\" specifier does not print anything.  When it is used,
specifiers must be given in order of decreasing size.  To the
right of \"%x\", trailing zero units are not output."
      ;; `time-date.el:269'.
      ;;--------------------------------------------------------------
      (let ((start 0)
            (units '(("y" "year"   31536000)
                     ("d" "day"       86400)
                     ("h" "hour"       3600)
                     ("m" "minute"       60)
                     ("s" "second"        1)
                     ("z")
                     ("x")))
            (usedunits '())
            (zeroflag #f)
            (larger #f)
            (prev #f)
            (name #f)
            (unit #f)
            (leading-zeropos #f)
            (trailing-zeropos #f)
            (fraction #f)
            (minus #f)
            (chop-leading #f)
            (chop-trailing #f))
        (parameterize ((*case-fold-search* #t))
          (let loop ()
            (when (string-match "%\\.?[0-9]*\\(,[0-9]\\)?\\(.\\)" string start)
              (set! start (match-end 0))
              (let ((spec (match-string 2 string)))
                (unless (string-equal spec "%")
                  (let ((match (assoc (downcase spec) units)))
                    (unless match
                      (error "Bad format specifier: `~a'" spec))
                    (when (assoc (downcase spec) usedunits)
                      (error "Multiple instances of specifier: `~a'" spec))
                    (if (or (string-equal (car match) "z")
                            (string-equal (car match) "x"))
                        (set! zeroflag #t)
                        (unless larger
                          (set! unit (nth 2 match))
                          (set! larger (and prev (> unit prev)))
                          (set! prev unit)))
                    (set! usedunits (cons match usedunits)))))
              (loop))))
        (when (and zeroflag larger)
          (error "Units are not in decreasing order of size"))
        (unless seconds
          (set! seconds (current-time)))
        (let ((negative (time-less-p seconds 0)))
          ;; Treat -0.0 like 0.0.
          (set! minus (if negative "-" #f))
          (set! seconds (if negative (time-subtract 0 seconds) seconds))
          (let ((s (time-convert seconds 'integer)))
            (set! fraction (time-subtract seconds s))
            (set! seconds s)))
        (for-each
         (lambda (u)
           ;; Emacs's `(cadr '("z"))' is nil; Scheme's is an error.
           (set! name (if (pair? (cdr u)) (cadr u) #f))
           (set! unit (nth 2 u))
           (when (string-match
                  (format "%%\\(\\.?[0-9]+\\)?\\(,[0-9]+\\)?\\(%s\\)"
                          (car u))
                  string)
             (cond
              ((string-equal (car u) "z")
               (set! chop-leading
                     (if leading-zeropos
                         (min leading-zeropos (match-beginning 0))
                         ;; The entire spec is zero, get past "%z" to last 0.
                         (+ 2 (match-beginning 0)))))
              ((string-equal (car u) "x")
               (set! chop-trailing #t))
              (else
               ;; Cf `article-make-date-line' in gnus-art.
               (let* ((num (floor-quotient seconds unit))
                      (is-zero (and (= num 0)
                                    (or (not (= unit 1))
                                        (time-equal-p 0 fraction)))))
                 ;; Start position of the first non-zero unit.
                 (when (and (not leading-zeropos) (not is-zero))
                   (set! leading-zeropos (match-beginning 0)))
                 (unless is-zero
                   (set! trailing-zeropos #f))
                 (when (and (not trailing-zeropos) is-zero)
                   (set! trailing-zeropos (match-beginning 0)))
                 (set! seconds (- seconds (* num unit)))
                 (let ((g1 (match-string 1 string))
                       (g2 (match-string 2 string))
                       (g3 (match-string 3 string)))
                   (set! string
                         (replace-match
                          (format
                           (if g2
                               (concat
                                "%"
                                (and g1
                                     (if (char=? (string-ref g1 0) #\.)
                                         (concat "0" (substring g1 1))
                                         g1))
                                (concat "." (substring g2 1))
                                "f%s")
                               (concat "%" g1 "d%s"))
                           (if (= unit 1)
                               ;; `float-time' rounds, then `format'
                               ;; rounds.  Oh well.
                               (float-time (time-add num fraction))
                               num)
                           (if (string-equal g3 (car u))
                               ""       ; lower-case, no unit-name
                               (format " %s%s" name
                                       (if (= num 1) "" "s"))))
                          #t #t string))))))))
         units)
        (let ((pre string))
          (when (and chop-trailing trailing-zeropos)
            (set! string (substring string 0 trailing-zeropos)))
          (when chop-leading
            (set! string (substring string chop-leading)))
          ;; If we ended up removing everything, return the formatted
          ;; string in full.
          (when (string=? string "")
            (set! string pre)))
        (set! string (replace-regexp-in-string "%[zx]" "" string))
        (concat minus (string-trim (string-replace "%%" "%" string)))))

    ;;----------------------------------------------------------------
    ;; The decoded-time arithmetic (`time-date.el:496'-`:695'). The
    ;; three `decoded-time--alter-*` helpers are written above
    ;; `decoded-time-add` (they are below it in Emacs, where a forward
    ;; reference is free); the file's order is otherwise Emacs's.
    ;;----------------------------------------------------------------

    (define (%dt-nil? v)
      ;; Emacs's nil is #f and '() here, and '() is true in Scheme.
      (or (not v) (null? v)))

    (define (%dt-or0 v) (if (%dt-nil? v) 0 v))

    (define (date-days-in-month year month)
      "The number of days in MONTH in YEAR."
      (unless (and (number? month) (<= 1 month 12))
        (error "Month ~a is invalid" month))
      (if (= month 2)
          (if (date-leap-year-p year) 29 28)
          (if (memv month '(1 3 5 7 8 10 12)) 31 30)))

    (define (date-ordinal-to-time year ordinal)
      "Convert a YEAR/ORDINAL to the equivalent `decoded-time' structure.
ORDINAL is the number of days since the start of the year, with
January 1st being 1."
      (let ((month 1))
        (let loop ()
          (when (> ordinal (date-days-in-month year month))
            (set! ordinal (- ordinal (date-days-in-month year month)))
            (set! month (+ month 1))
            (loop)))
        (list #f #f #f ordinal month year #f #f #f)))

    (define (decoded-time--alter-month time increase)
      "Increase or decrease the month in TIME by 1."
      (if increase
          (begin
            (incf (decoded-time-month time))
            (when (> (decoded-time-month time) 12)
              (setf (decoded-time-month time) 1)
              (incf (decoded-time-year time))))
          (begin
            (decf (decoded-time-month time))
            (when (= 0 (decoded-time-month time))
              (setf (decoded-time-month time) 12)
              (decf (decoded-time-year time))))))

    (define (decoded-time--alter-day time increase)
      "Increase or decrease the day in TIME by 1."
      (if increase
          (begin
            (incf (decoded-time-day time))
            (when (> (decoded-time-day time)
                     (date-days-in-month (decoded-time-year time)
                                         (decoded-time-month time)))
              (setf (decoded-time-day time) 1)
              (decoded-time--alter-month time #t)))
          (begin
            (decf (decoded-time-day time))
            (when (= 0 (decoded-time-day time))
              (decoded-time--alter-month time #f)
              (setf (decoded-time-day time)
                    (date-days-in-month (decoded-time-year time)
                                        (decoded-time-month time)))))))

    (define (decoded-time--alter-second time seconds)
      "Increase the time in TIME by SECONDS."
      (let* ((time-sec (time-convert (%dt-or0 (decoded-time-second time)) #t))
             (time-hz (cdr time-sec))
             (old (time-add
                   time-sec
                   (time-convert
                    (+ (* 3600 (%dt-or0 (decoded-time-hour time)))
                       (* 60 (%dt-or0 (decoded-time-minute time))))
                    time-hz)))
             (new (time-convert (time-add old seconds) #t))
             (new-hz (cdr new))
             (secsperday (time-convert 86400 new-hz)))
        ;; Hm... DST...
        (let loop ()
          (when (time-less-p new 0)
            (decoded-time--alter-day time #f)
            (set! new (time-add new secsperday))
            (loop)))
        (let loop ()
          (when (not (time-less-p new secsperday))
            (decoded-time--alter-day time #t)
            (set! new (time-subtract new secsperday))
            (loop)))
        (let ((sec (time-convert new 'integer)))
          (setf (decoded-time-second time)
                (time-add (time-convert (remainder sec 60) new-hz)
                          (time-subtract
                           new (time-convert sec new-hz)))
                (decoded-time-minute time)
                (remainder (quotient sec 60) 60)
                (decoded-time-hour time)
                (quotient sec 3600)))))

    (define (decoded-time-add time delta)
      "Add DELTA to TIME, both of which are `decoded-time' structures.
TIME should represent a time, while DELTA should have non-nil
entries only for the values that should be altered.

For instance, if you want to \"add two months\" to TIME, then
leave all other fields but the month field in DELTA nil, and make
the month field 2.  For instance:

  (decoded-time-add (decode-time) (make-decoded-time :month 2))

The values in DELTA can be negative.

If applying a month/year delta leaves the time spec invalid, it
is decreased to be valid (\"add one month\" to January 31st 2019
will yield a result of February 28th 2019 and \"add one year\" to
February 29th 2020 will result in February 28th 2021).

Fields are added in a most to least significant order, so if the
adjustment described above happens, it happens before adding
days, hours, minutes or seconds.

When changing the time bits in TIME (i.e., second/minute/hour),
changes in daylight saving time are not taken into account."
      (let ((time (copy-sequence time))
            (seconds #f))
        ;; Years are simple.
        (let ((y (decoded-time-year delta)))
          (when (not (%dt-nil? y))
            (incf (decoded-time-year time) y)))

        ;; Months are pretty simple, but start at 1 (for January).
        (let ((m (decoded-time-month delta)))
          (when (not (%dt-nil? m))
            (let ((new (+ (- (decoded-time-month time) 1) m)))
              (setf (decoded-time-month time) (+ 1 (mod new 12)))
              (incf (decoded-time-year time) (floor-quotient new 12)))))

        ;; Adjust for month length (as described in the doc string).
        (setf (decoded-time-day time)
              (min (date-days-in-month (decoded-time-year time)
                                       (decoded-time-month time))
                   (decoded-time-day time)))

        ;; Days are iterative.
        (let ((days (decoded-time-day delta)))
          (when (not (%dt-nil? days))
            (let ((increase (> days 0))
                  (n (abs days)))
              (let loop ()
                (when (> n 0)
                  (decoded-time--alter-day time increase)
                  (set! n (- n 1))
                  (loop))))))

        ;; Do the time part, which is pretty simple (except for leap
        ;; seconds, I guess). Time zone adjustments are basically the
        ;; same as time adjustments.
        (set! seconds (time-convert (%dt-or0 (decoded-time-second delta)) #t))
        (set! seconds
              (time-add seconds
                        (time-convert
                         (+ (* (%dt-or0 (decoded-time-hour delta)) 3600)
                            (* (%dt-or0 (decoded-time-minute delta)) 60)
                            (%dt-or0 (decoded-time-zone delta)))
                         (cdr seconds))))
        (decoded-time--alter-second time seconds)
        time))

    (define (make-decoded-time . kwargs)
      "Return a `decoded-time' structure with only the keywords given filled out."
      ;; `make-decoded-time` is a `cl-defun` over the nine fields; the
      ;; keywords are data (`:month`) at the call sites here, as
      ;; everywhere else in this tree.
      ;;--------------------------------------------------------------
      (let ((second #f) (minute #f) (hour #f) (day #f) (month #f)
            (year #f) (dst -1) (zone #f))
        (let loop ((rest kwargs))
          (when (pair? rest)
            (let ((k (car rest)) (v (and (pair? (cdr rest)) (cadr rest))))
              (cond ((eq? k ':second) (set! second v))
                    ((eq? k ':minute) (set! minute v))
                    ((eq? k ':hour) (set! hour v))
                    ((eq? k ':day) (set! day v))
                    ((eq? k ':month) (set! month v))
                    ((eq? k ':year) (set! year v))
                    ((eq? k ':dst) (set! dst v))
                    ((eq? k ':zone) (set! zone v)))
              (loop (cddr rest)))))
        (list second minute hour day month year #f dst zone)))

    (define (decoded-time-set-defaults time . rest)
      "Set most nil values in `decoded-time' TIME to default values.
This can set TIME's year, month, day, hour, minute and second.
The default value is based on January 1st, 1970 at midnight.
This year is used to guarantee portability; see Info
node `(elisp) Time of Day'.

Optional argument DEFAULT-ZONE specifies what time zone to
default to when TIME's time zone is nil (meaning local time).

TIME is modified and returned."
      (let ((default-zone (if (pair? rest) (car rest) #f)))
        (unless (decoded-time-second time)
          (setf (decoded-time-second time) 0))
        (unless (decoded-time-minute time)
          (setf (decoded-time-minute time) 0))
        (unless (decoded-time-hour time)
          (setf (decoded-time-hour time) 0))

        (unless (decoded-time-day time)
          (setf (decoded-time-day time) 1))
        (unless (decoded-time-month time)
          (setf (decoded-time-month time) 1))
        (unless (decoded-time-year time)
          (setf (decoded-time-year time) 1970))

        (when (%dt-nil? (decoded-time-zone time))
          (setf (decoded-time-zone time) default-zone))

        ;; Do not set decoded-time-weekday or decoded-time-dst,
        ;; as encode-time can infer them well enough when unknown.
        time))

    (define (decoded-time-period time)
      "Interpret TIME as a period and return its length in seconds.
For computational purposes, years are 365 days long and months
are 30 days long."
      (+ (if (pair? (decoded-time-second time))
             ;; Fractional second.
             (/ (inexact (car (decoded-time-second time)))
                (cdr (decoded-time-second time)))
             (%dt-or0 (decoded-time-second time)))
         (* (%dt-or0 (decoded-time-minute time)) 60)
         (* (%dt-or0 (decoded-time-hour time)) 60 60)
         (* (%dt-or0 (decoded-time-day time)) 60 60 24)
         (* (%dt-or0 (decoded-time-month time)) 60 60 24 30)
         (* (%dt-or0 (decoded-time-year time)) 60 60 24 365)))
))
