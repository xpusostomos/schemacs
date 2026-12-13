(define-library (schemacs timezone)
  ;; GNU Emacs's `lisp/timezone.el', ported whole: the obsolete time
  ;; zone name table, the date and time parsers, and the constructors
  ;; (`timezone-make-date-arpa-standard', `timezone-make-date-sortable')
  ;; and calendar helpers.
  ;;
  ;; The file is self-contained in Emacs: no requires. Here its two
  ;; primitives are `current-time-zone' (`timefns.scm', its timefns.c
  ;; home) and `time-add' (calendar/time-date.scm), plus `make-obsolete
  ;; variable' (`byte-run.scm') for the old table's declaration.
  ;;
  ;; Departures:
  ;;   * a vector literal is `#(...)`, as elsewhere;
  ;;   * `int-to-string' is `number->string';
  ;;   * Emacs's `(floor A B)' is the two-argument floor, which Scheme
  ;;     does not have: `%floor-quotient' rounds toward negative
  ;;     infinity, as the C does;
  ;;   * `(length DATE)' on a string is `string-length';
  ;;   * `char-to-string' of one character is a one-character substring.

  (import
    (scheme base)
    (only (schemacs fns)
          rassq copy-sequence)
    (only (schemacs search)
          string-match match-string match-beginning)
    (only (schemacs textprop)
          text-properties-at next-property-change set-text-properties)
    (only (schemacs casefiddle)
          upcase capitalize)
    (only (schemacs editfns)
          format)
    (only (schemacs data)
          aref string-to-number)
    (only (schemacs timefns)
          current-time-zone format-time-string time-add)
    (only (schemacs core byte-run)
          make-obsolete-variable))

  (export
   timezone-world-timezones timezone-months-assoc
   timezone-make-date-arpa-standard timezone-make-date-sortable
   timezone-make-arpa-date timezone-make-sortable-date
   timezone-make-time-string timezone-parse-date timezone-parse-time
   timezone-zone-to-minute timezone-time-from-absolute
   timezone-time-zone-from-absolute timezone-fix-time
   timezone-last-day-of-month timezone-leap-year-p timezone-day-number
   timezone-absolute-from-gregorian)

  (begin

    (define timezone-world-timezones
      '(("PST" .  -800)
        ("PDT" .  -700)
        ("MST" .  -700)
        ("MDT" .  -600)
        ("CST" .  -600)
        ("CDT" .  -500)
        ("EST" .  -500)
        ("EDT" .  -400)
        ("AST" .  -400)
        ("NST" .  -330)
        ("UT"  .  +000)
        ("GMT" .  +000)
        ("BST" .  +100)
        ("MET" .  +100)
        ("EET" .  +200)
        ("JST" .  +900)
        ("GMT+1"  .  +100) ("GMT+2"  .  +200) ("GMT+3"  .  +300)
        ("GMT+4"  .  +400) ("GMT+5"  .  +500) ("GMT+6"  .  +600)
        ("GMT+7"  .  +700) ("GMT+8"  .  +800) ("GMT+9"  .  +900)
        ("GMT+10" . +1000) ("GMT+11" . +1100) ("GMT+12" . +1200) ("GMT+13" . +1300)
        ("GMT-1"  .  -100) ("GMT-2"  .  -200) ("GMT-3"  .  -300)
        ("GMT-4"  .  -400) ("GMT-5"  .  -500) ("GMT-6"  .  -600)
        ("GMT-7"  .  -700) ("GMT-8"  .  -800) ("GMT-9"  .  -900)
        ("GMT-10" . -1000) ("GMT-11" . -1100) ("GMT-12" . -1200)))

    (make-obsolete-variable
     'timezone-world-timezones
     "use numeric time zone abbreviations or `current-time-zone' instead."
     "32.1")

    (define timezone-months-assoc
      '(("JAN" .  1)("FEB" .  2)("MAR" .  3)
        ("APR" .  4)("MAY" .  5)("JUN" .  6)
        ("JUL" .  7)("AUG" .  8)("SEP" .  9)
        ("OCT" . 10)("NOV" . 11)("DEC" . 12)))

    (define (%floor-quotient a b)
      ;; Emacs's `(floor A B)': the quotient rounded toward negative
      ;; infinity. Guile's `quotient' truncates toward zero.
      ;;--------------------------------------------------------------
      (let ((q (quotient a b)))
        (if (and (< a 0) (not (= (* q b) a)))
            (- q 1)
            q)))

    (define (timezone-make-date-arpa-standard date . rest)
      "Convert DATE to an arpanet standard date.
Optional 2nd argument LOCAL specifies the default local timezone of the DATE;
if nil, GMT is assumed.
Optional 3rd argument TIMEZONE specifies a time zone to be represented in;
if nil, the local time zone is assumed."
      (let ((local (and (pair? rest) (car rest)))
            (timezone (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (let ((new (timezone-fix-time date local timezone)))
          (timezone-make-arpa-date (aref new 0) (aref new 1) (aref new 2)
                                   (timezone-make-time-string
                                    (aref new 3) (aref new 4) (aref new 5))
                                   (aref new 6)))))

    (define (timezone-make-date-sortable date . rest)
      "Convert DATE to a sortable date string.
Optional 2nd argument LOCAL specifies the default local timezone of the DATE;
if nil, GMT is assumed.
Optional 3rd argument TIMEZONE specifies a timezone to be represented in;
if nil, the local time zone is assumed."
      (let ((local (and (pair? rest) (car rest)))
            (timezone (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (let ((new (timezone-fix-time date local timezone)))
          (timezone-make-sortable-date (aref new 0) (aref new 1) (aref new 2)
                                       (timezone-make-time-string
                                        (aref new 3) (aref new 4) (aref new 5))))))

    ;; Parsers and Constructors of Date and Time

    (define (timezone-make-arpa-date year month day time . rest)
      "Make arpanet standard date string from YEAR, MONTH, DAY, and TIME.
Optional argument TIMEZONE specifies a time zone."
      (let ((timezone (and (pair? rest) (car rest))))
        (let ((zone
               (if (pair? timezone)
                   (format-time-string "%z" 0 (or timezone 0))
                   timezone)))
          (format "%02d %s %04d %s %s"
                  day
                  (capitalize (car (rassq month timezone-months-assoc)))
                  year
                  time
                  zone))))

    (define (timezone-make-sortable-date year month day time)
      "Make sortable date string from YEAR, MONTH, DAY, and TIME."
      (format "%4d%02d%02d%s" year month day time))

    (define (timezone-make-time-string hour minute second)
      "Make time string from HOUR, MINUTE, and SECOND."
      (format "%02d:%02d:%02d" hour minute second))

    (define (timezone-parse-date date)
      "Parse DATE and return a vector [YEAR MONTH DAY TIME TIMEZONE].
Two-digit dates are `windowed'.  Those <69 have 2000 added; otherwise 1900
is added.  Three-digit dates have 1900 added.
TIMEZONE is nil for DATEs without a zone field."
      ;; Get rid of any text properties.
      (when (and (string? date)
                 (or (text-properties-at 0 date)
                     (next-property-change 0 date)))
        (set! date (copy-sequence date))
        (set-text-properties 0 (string-length date) #f date))
      (let ((date (or date ""))
            (year #f)
            (month #f)
            (day #f)
            (time #f)
            (zone #f))
        (cond ((string-match
                "\\([0-9]+\\)[ \t]+\\([^ \t,]+\\)[ \t]+\\([0-9]+\\)[ \t]+\\([0-9]+:[0-9:]+\\)[ \t]+\\([-+a-zA-Z0-9]+\\)" date)
               (begin (set! year 3) (set! month 2) (set! day 1) (set! time 4) (set! zone 5)))
              ((string-match
                "\\([0-9]+\\)[ \t]+\\([^ \t,]+\\)[ \t]+\\([0-9]+\\)[ \t]+\\([0-9]+:[0-9:]+\\)[ \t]*\\'" date)
               (begin (set! year 3) (set! month 2) (set! day 1) (set! time 4) (set! zone #f)))
              ((string-match
                "\\([^ \t,]+\\),[ \t]+\\([0-9]+\\)[ \t]+\\([^ \t,]+\\)[ \t]+\\([0-9]+:[0-9:]+\\)[ \t]+\\(T[ \t]+\\|\\)\\([0-9]+\\)[ \t]*\\'" date)
               (begin (set! year 6) (set! month 3) (set! day 2) (set! time 4) (set! zone #f)))
              ((string-match
                "\\([^ \t,]+\\),[ \t]+\\([0-9]+\\)[ \t]+\\([^ \t,]+\\)[ \t]+\\([0-9]+:[0-9:]+\\)[ \t]+\\(T[ \t]+\\|\\)\\([0-9]+\\)[ \t]*\\([-+a-zA-Z0-9]+\\)" date)
               (begin (set! year 6) (set! month 3) (set! day 2) (set! time 4) (set! zone 7)))
              ((string-match
                "\\([^ \t,]+\\)[ \t]+\\([0-9]+\\)[ \t]+\\([0-9]+:[0-9:]+\\)[ \t]+\\([0-9]+\\)" date)
               (begin (set! year 4) (set! month 1) (set! day 2) (set! time 3) (set! zone #f)))
              ((string-match
                "\\([^ \t,]+\\)[ \t]+\\([0-9]+\\)[ \t]+\\([0-9]+:[0-9:]+\\)[ \t]+\\([-+a-zA-Z0-9]+\\)[ \t]+\\([0-9]+\\)" date)
               (begin (set! year 5) (set! month 1) (set! day 2) (set! time 3) (set! zone 4)))
              ((string-match
                "\\([0-9]+\\)[ \t]+\\([^ \t,]+\\)[ \t]+\\([0-9]+\\)[ \t]+\\([0-9]+\\)[ \t]*\\([-+a-zA-Z0-9]+\\)" date)
               (begin (set! year 3) (set! month 2) (set! day 1) (set! time 4) (set! zone 5)))
              ((string-match
                "\\([0-9]+\\)-\\([A-Za-z]+\\)-\\([0-9]+\\)[ \t]+\\([0-9]+:[0-9]+:[0-9]+\\)\\(\\.[0-9]+\\)?[ \t]+\\([-+a-zA-Z0-9]+\\)" date)
               (begin (set! year 3) (set! month 2) (set! day 1) (set! time 4) (set! zone 6)))
              ((string-match
                "\\([0-9]+\\)-\\([A-Za-z]+\\)-\\([0-9]+\\)[ \t]+\\([0-9]+:[0-9]+:[0-9]+\\)\\(\\.[0-9]+\\)?" date)
               (begin (set! year 3) (set! month 2) (set! day 1) (set! time 4) (set! zone #f)))
              ((string-match
                "\\([0-9]+\\)-\\([0-9]+\\)-\\([0-9]+\\)[ \t]+\\([0-9]+:[0-9]+:[0-9]+\\)[ \t]+\\([-+a-zA-Z0-9]+\\)" date)
               (begin (set! year 1) (set! month 2) (set! day 3) (set! time 4) (set! zone 5)))
              ((string-match
                "\\([0-9]\\{4\\}\\)-?\\([0-9]\\{0,2\\}\\)-?\\([0-9]\\{0,2\\}\\)[T \t]+\\([0-9]\\{0,2\\}:?[0-9]\\{0,2\\}:?[0-9]\\{0,2\\}\\)[ \t]*\\([-+a-zA-Z]+[0-9:]*\\)" date)
               (begin (set! year 1) (set! month 2) (set! day 3) (set! time 4) (set! zone 5)))
              ((string-match
                "\\([0-9]\\{4\\}\\)-?\\([0-9]\\{0,2\\}\\)-?\\([0-9]\\{0,2\\}\\)[T \t]+\\([0-9]+:?[0-9]+:?[0-9]+\\)" date)
               (begin (set! year 1) (set! month 2) (set! day 3) (set! time 4) (set! zone #f))))

        (when year
          (set! year (match-string year date))
          ;; Guess ambiguous years. Assume years < 69 don't predate the
          ;; Unix Epoch, so are 2000+. Three-digit years are assumed to
          ;; be relative to 1900.
          (when (< (string-length year) 4)
            (let ((y (string-to-number year)))
              (when (< y 69)
                (set! y (+ y 100)))
              (set! year (number->string (+ 1900 y)))))
          (set! month
                (if (or (= (aref date (+ (match-beginning month) 2)) 45)
                        (let ((n (string-to-number
                                  (substring date
                                             (+ (match-beginning month) 2)
                                             (+ (match-beginning month) 3)))))
                          (= (aref (number->string n) 0)
                             (aref date (+ (match-beginning month) 2)))))
                    ;; Handle numeric months, spanning exactly two digits.
                    (substring date
                               (match-beginning month)
                               (+ (match-beginning month) 2))
                    (let* ((string (substring date
                                              (match-beginning month)
                                              (+ (match-beginning month) 3)))
                           (monthnum
                            (cdr (assoc (upcase string) timezone-months-assoc))))
                      (when monthnum
                        (number->string monthnum)))))
          (set! day (match-string day date))
          (set! time (match-string time date)))
        (when zone (set! zone (match-string zone date)))
        ;; Return a vector.
        (if (and year month)
            (vector year month day time zone)
            (vector "0" "0" "0" "0" #f))))

    (define (timezone-parse-time time)
      "Parse TIME (HH:MM:SS) and return a vector [hour minute second].
Recognize HH:MM:SS, HH:MM, HHMMSS, HHMM."
      (let ((time (or time ""))
            (hour #f) (minute #f) (second #f))
        (cond ((string-match "\\`\\([0-9]+\\):\\([0-9]+\\):\\([0-9]+\\)\\'" time)
               (begin (set! hour 1) (set! minute 2) (set! second 3)))
              ((string-match "\\`\\([0-9]+\\):\\([0-9]+\\)\\'" time)
               (begin (set! hour 1) (set! minute 2) (set! second #f)))
              ((string-match "\\`\\([0-9][0-9]\\)\\([0-9][0-9]\\)\\([0-9][0-9]\\)\\'" time)
               (begin (set! hour 1) (set! minute 2) (set! second 3)))
              ((string-match "\\`\\([0-9][0-9]\\)\\([0-9][0-9]\\)\\'" time)
               (begin (set! hour 1) (set! minute 2) (set! second #f))))
        (vector
         (if hour (match-string hour time) "0")
         (if minute (match-string minute time) "0")
         (if second (match-string second time) "0"))))

    ;; Miscellaneous

    (define (timezone-zone-to-minute timezone)
      "Translate TIMEZONE to an integer minute offset from GMT.
TIMEZONE can be a cons cell containing the output of `current-time-zone',
or an integer of the form +-HHMM, or a time zone name."
      (cond
       ((pair? timezone)
        (/ (car timezone) 60))
       (timezone
        (let ((cell (assoc (if (string? timezone)
                               (upcase timezone)
                               ;; Emacs's `upcase' of a non-negative
                               ;; character code is the code itself, and a
                               ;; negative one signals char-or-string-p.
                               (if (>= timezone 0)
                                   timezone
                                   (error "Wrong type argument: char-or-string-p, ~a"
                                          timezone)))
                           timezone-world-timezones)))
          (set! timezone (or (and cell (cdr cell)) timezone)))
        (when (string? timezone)
          (set! timezone (string-to-number timezone)))
        (let* ((abszone (abs timezone))
               (minutes (+ (* 60 (quotient abszone 100)) (modulo abszone 100))))
          (if (< timezone 0) (- minutes) minutes)))
       (else 0)))

    (define (timezone-time-from-absolute date seconds)
      "Compute the UTC time equivalent to DATE at time SECONDS after midnight."
      (let* ((current-time-origin 719163)
             (days (- date current-time-origin))
             (seconds-per-day 86400)
             (day-seconds (* days seconds-per-day)))
        (guard (e (else #f)) (time-add day-seconds seconds))))

    (define (timezone-time-zone-from-absolute date seconds)
      "Compute the local time zone for DATE at time SECONDS after midnight."
      (let ((utc-time (timezone-time-from-absolute date seconds)))
        (and utc-time
             (let ((zone (current-time-zone utc-time)))
               (and (car zone) zone)))))

    (define (timezone-fix-time date local timezone)
      "Convert DATE (default timezone LOCAL) to YYYY-MM-DD-HH-MM-SS-ZONE vector.
If LOCAL is nil, it is assumed to be GMT.
If TIMEZONE is nil, use the local time zone."
      (let* ((date   (timezone-parse-date date))
             (year   (string-to-number (aref date 0)))
             (year   (cond ((< year 69) (+ year 2000))
                           ((< year 100) (+ year 1900))
                           ((< year 1000) (+ year 1900))
                           (else year)))
             (month  (string-to-number (aref date 1)))
             (day    (string-to-number (aref date 2)))
             (time   (timezone-parse-time (aref date 3)))
             (hour   (string-to-number (aref time 0)))
             (minute (string-to-number (aref time 1)))
             (second (string-to-number (aref time 2)))
             (local  (or (aref date 4) local))
             (timezone
              (or timezone
                  (timezone-time-zone-from-absolute
                   (timezone-absolute-from-gregorian month day year)
                   (+ second (* 60 (+ minute (* 60 hour)))))))
             (diff   (- (timezone-zone-to-minute timezone)
                        (timezone-zone-to-minute local)))
             (minute (+ minute diff))
             (hour-fix (%floor-quotient minute 60)))
        (set! hour (+ hour hour-fix))
        (set! minute (- minute (* 60 hour-fix)))
        ;; HOUR may be larger than 24 or smaller than 0.
        (cond ((<= 24 hour)
               (set! hour (- hour 24))
               (set! day (+ day 1))
               (when (< (timezone-last-day-of-month month year) day)
                 (set! month (+ month 1))
                 (set! day 1)
                 (when (< 12 month)
                   (set! month 1)
                   (set! year (+ year 1)))))
              ((> 0 hour)
               (set! hour (+ hour 24))
               (set! day (- day 1))
               (when (> 1 day)
                 (set! month (- month 1))
                 (when (> 1 month)
                   (set! month 12)
                   (set! year (- year 1)))
                 (set! day (timezone-last-day-of-month month year)))))
        (vector year month day hour minute second timezone)))

    (define (timezone-last-day-of-month month year)
      "The last day in MONTH during YEAR."
      (if (and (= month 2) (timezone-leap-year-p year))
          29
          (aref #(31 28 31 30 31 30 31 31 30 31 30 31) (- month 1))))

    (define (timezone-leap-year-p year)
      "Return t if YEAR is a Gregorian leap year."
      (or (and (zero? (modulo year 4))
               (not (zero? (modulo year 100))))
          (zero? (modulo year 400))))

    (define (timezone-day-number month day year)
      "Return the day number within the year of the date month/day/year."
      (let ((day-of-year (+ day (* 31 (- month 1)))))
        (when (> month 2)
          (set! day-of-year (- day-of-year (quotient (+ 23 (* 4 month)) 10)))
          (when (timezone-leap-year-p year)
            (set! day-of-year (+ day-of-year 1))))
        day-of-year))

    (define (timezone-absolute-from-gregorian month day year)
      "The number of days between the Gregorian date 12/31/1 BC and month/day/year."
      (+ (timezone-day-number month day year)
         (* 365 (- year 1))
         (quotient (- year 1) 4)
         (- (quotient (- year 1) 100))
         (quotient (- year 1) 400)))
    ))
