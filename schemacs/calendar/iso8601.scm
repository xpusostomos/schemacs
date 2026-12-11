(define-library (schemacs calendar iso8601)
  ;; GNU Emacs's `lisp/calendar/iso8601.el' (`iso8601.el:1-401'),
  ;; ported whole in the file's order. The parser is Emacs's own - the
  ;; tree's `string-match` is the regexp engine ported from
  ;; `regex-emacs.c' - and `decoded-time-add`/`decoded-time-set-defaults`
  ;; are `time-date.scm`'s (the file Emacs has them in).
  ;;
  ;; **Representation**: a decoded time is Emacs's nine-element list.
  ;; This tree's nil is both #f and '(), and '() is true in Scheme, so
  ;; every Emacs nil test on a parsed field goes through `%nil?` or an
  ;; explicit pair?/string? test. A missing field is #f (the C's nil)
  ;; and `iso8601--value` defaults it.

  (import
    (scheme base)
    (scheme char)
    (only (guile) log truncate)
    (only (schemacs fns) concat mapcar mapconcat nth length> copy-sequence)
    (only (schemacs subr) string-replace replace-regexp-in-string
          split-string)
    (only (schemacs search) string-match match-string)
    (only (schemacs data) string-to-number)
    (only (schemacs simple) decoded-time-second decoded-time-minute
          decoded-time-hour decoded-time-day decoded-time-month
          decoded-time-year decoded-time-weekday decoded-time-dst
          decoded-time-zone)
    (only (schemacs core gv) setf)
    (only (schemacs timefns) encode-time decode-time time-subtract)
    (only (schemacs calendar time-date) decoded-time-set-defaults
          decoded-time-add date-leap-year-p date-ordinal-to-time))

  (export iso8601--concat-regexps iso8601--year-match
          iso8601--full-date-match iso8601--without-day-match
          iso8601--outdated-date-match
          iso8601--outdated-reduced-precision-date-match
          iso8601--week-date-match iso8601--ordinal-date-match
          iso8601--date-match iso8601--time-match iso8601--zone-match
          iso8601--full-time-match iso8601--combined-match
          iso8601--duration-full-match iso8601--duration-week-match
          iso8601--duration-combined-match iso8601--duration-match
          iso8601--zone-dst iso8601-parse iso8601-parse-date
          iso8601-parse-time iso8601--decimalize iso8601-parse-zone
          iso8601-valid-p iso8601-parse-duration iso8601-parse-interval
          iso8601--match iso8601--value iso8601--decoded-time
          iso8601--encode-time)

  (begin

    (define (iso8601--concat-regexps regexps)
      (mapconcat (lambda (regexp)
                   (concat "\\(?:"
                           (string-replace "(" "(?:" regexp)
                           "\\)"))
                 regexps "\\|"))

    (define iso8601--year-match
      "\\([+-]?[0-9][0-9][0-9][0-9]\\)")
    (define iso8601--full-date-match
      "\\([+-]?[0-9][0-9][0-9][0-9]\\)-?\\([0-9][0-9]\\)-?\\([0-9][0-9]\\)")
    (define iso8601--without-day-match
      "\\([+-]?[0-9][0-9][0-9][0-9]\\)-\\([0-9][0-9]\\)")
    (define iso8601--outdated-date-match
      "--\\([0-9][0-9]\\)-?\\([0-9][0-9]\\)")
    (define iso8601--outdated-reduced-precision-date-match
      "---?\\([0-9][0-9]\\)")
    (define iso8601--week-date-match
      "\\([+-]?[0-9][0-9][0-9][0-9]\\)-?W\\([0-9][0-9]\\)-?\\([0-9]\\)?")
    (define iso8601--ordinal-date-match
      "\\([+-]?[0-9][0-9][0-9][0-9]\\)-?\\([0-9][0-9][0-9]\\)")
    (define iso8601--date-match
      (iso8601--concat-regexps
       (list iso8601--year-match
             iso8601--full-date-match
             iso8601--without-day-match
             iso8601--outdated-date-match
             iso8601--outdated-reduced-precision-date-match
             iso8601--week-date-match
             iso8601--ordinal-date-match)))

    (define iso8601--time-match
      "\\([0-9][0-9]\\):?\\([0-9][0-9]\\)?:?\\([0-9][0-9]\\)?[.,]?\\([0-9]*\\)")

    (define iso8601--zone-match
      "\\(Z\\|\\([+-]\\)\\([0-9][0-9]\\):?\\([0-9][0-9]\\)?\\)")

    (define iso8601--full-time-match
      (concat "\\(" (string-replace "(" "(?:" iso8601--time-match) "\\)"
              "\\(" iso8601--zone-match "\\)?"))

    (define iso8601--combined-match
      (concat "\\(" iso8601--date-match "\\)"
              "\\(?:T\\("
              (string-replace "(" "(?:" iso8601--time-match)
              "\\)"
              "\\(" iso8601--zone-match "\\)?\\)?"))

    (define iso8601--duration-full-match
      "P\\([0-9]+Y\\)?\\([0-9]+M\\)?\\([0-9]+D\\)?\\(T\\([0-9]+H\\)?\\([0-9]+M\\)?\\([0-9]+S\\)?\\)?")
    (define iso8601--duration-week-match
      "P\\([0-9]+\\)W")
    (define iso8601--duration-combined-match
      (concat "P" iso8601--combined-match))
    (define iso8601--duration-match
      (iso8601--concat-regexps
       (list iso8601--duration-full-match
             iso8601--duration-week-match
             iso8601--duration-combined-match)))

    ;; "Z" and "z" are standard time; nil and [-+][0-9][0-9]... are
    ;; local time with unknown DST.
    (define (iso8601--zone-dst zone)
      ;; `iso8601.el:106'. A one-character zone is "Z"; an absent zone
      ;; has length 0 in Emacs (where `(length nil)` is 0) and answers
      ;; -1. This tree's nil is #f, so the test names it.
      (if (and (string? zone) (= (string-length zone) 1)) #f -1))

    (define (%nil? v) (or (not v) (null? v)))

    (define (iso8601-parse string . rest)
      "Parse an ISO 8601 date/time string and return a `decode-time' structure."
      ;; `iso8601.el:109'.
      ;;--------------------------------------------------------------
      (let ((form (if (pair? rest) (car rest) #f)))
        (if (not (iso8601-valid-p string))
            (error "wrong-type-argument ~s" string)
            (let* ((date-string (match-string 1 string))
                   (time-string (match-string 2 string))
                   (zone-string (match-string 3 string))
                   (date (iso8601-parse-date date-string)))
              ;; The time portion is optional.
              (when time-string
                (let ((time (iso8601-parse-time time-string form)))
                  (setf (decoded-time-hour date) (decoded-time-hour time))
                  (setf (decoded-time-minute date) (decoded-time-minute time))
                  (setf (decoded-time-second date) (decoded-time-second time))))
              ;; The time zone is optional.
              (when zone-string
                (setf (decoded-time-zone date)
                      ;; The time zone in decoded times are in seconds.
                      (* (iso8601-parse-zone zone-string) 60))
                (setf (decoded-time-dst date) (iso8601--zone-dst zone-string)))
              date))))

    (define (iso8601-parse-date string)
      "Parse STRING (in ISO 8601 format) and return a `decode-time' value."
      ;; `iso8601.el:143'.
      ;;--------------------------------------------------------------
      (cond
       ;; Just a year: [+-]YYYY.
       ((iso8601--match iso8601--year-match string)
        (iso8601--decoded-time
         ':year (string-to-number string)))
       ;; Calendar dates: YYYY-MM-DD and variants.
       ((iso8601--match iso8601--full-date-match string)
        (iso8601--decoded-time
         ':year (string-to-number (match-string 1 string))
         ':month (match-string 2 string)
         ':day (match-string 3 string)))
       ;; Calendar date without day: YYYY-MM.
       ((iso8601--match iso8601--without-day-match string)
        (iso8601--decoded-time
         ':year (string-to-number string)
         ':month (match-string 2 string)))
       ;; Outdated date without year: --MM-DD
       ((iso8601--match iso8601--outdated-date-match string)
        (iso8601--decoded-time
         ':month (match-string 1 string)
         ':day (match-string 2 string)))
       ;; Week dates: YYYY-Www-D
       ((iso8601--match iso8601--week-date-match string)
        (let* ((year (string-to-number string))
               (week (string-to-number (match-string 2 string)))
               (day-of-week (if (match-string 3 string)
                                (string-to-number (match-string 3 string))
                                #f))
               (jan-start (decoded-time-weekday
                           (decode-time
                            (iso8601--encode-time
                             (iso8601--decoded-time ':year year
                                                    ':month 1
                                                    ':day 4)))))
               (correction (+ (if (= 0 jan-start) 7 jan-start) 3))
               (ordinal (+ (* week 7) (or day-of-week 0) (- correction))))
          (cond
           ;; Monday 29 December 2008 is written "2009-W01-1".
           ((< ordinal 1)
            (set! year (- year 1))
            (set! ordinal (+ ordinal (if (date-leap-year-p year) 366 365))))
           ;; Sunday 3 January 2010 is written "2009-W53-7".
           ((> ordinal (if (date-leap-year-p year) 366 365))
            (set! ordinal (- ordinal (if (date-leap-year-p year) 366 365)))
            (set! year (+ year 1))))
          (let ((month-day (date-ordinal-to-time year ordinal)))
            (iso8601--decoded-time ':year year
                                   ':month (decoded-time-month month-day)
                                   ':day (decoded-time-day month-day)))))
       ;; Ordinal dates: YYYY-DDD
       ((iso8601--match iso8601--ordinal-date-match string)
        (let* ((year (string-to-number (match-string 1 string)))
               (ordinal (string-to-number (match-string 2 string)))
               (month-day (date-ordinal-to-time year ordinal)))
          (iso8601--decoded-time ':year year
                                 ':month (decoded-time-month month-day)
                                 ':day (decoded-time-day month-day))))
       ;; Obsolete format with implied year: --MM
       ((iso8601--match "--\\([0-9][0-9]\\)" string)
        (iso8601--decoded-time
         ':month (string-to-number (match-string 1 string))))
       ;; Obsolete format with implied year and month: ---DD
       ((iso8601--match "---\\([0-9][0-9]\\)" string)
        (iso8601--decoded-time
         ':day (string-to-number (match-string 1 string))))
       (else (error "wrong-type-argument ~s" string))))

    (define (iso8601-parse-time string . rest)
      "Parse STRING, which should be an ISO 8601 time string."
      ;; `iso8601.el:238'.
      ;;--------------------------------------------------------------
      (let ((form (if (pair? rest) (car rest) #f)))
        (if (not (iso8601--match iso8601--full-time-match string))
            (error "wrong-type-argument ~s" string)
            (let ((time (match-string 1 string))
                  (zone (match-string 2 string)))
              (if (not (iso8601--match iso8601--time-match time))
                  (error "wrong-type-argument ~s" string)
                  (let* ((hour (string-to-number (match-string 1 time)))
                         (minute (if (match-string 2 time)
                                     (string-to-number (match-string 2 time))
                                     #f))
                         (second (if (match-string 3 time)
                                     (string-to-number (match-string 3 time))
                                     #f))
                         (frac-string (match-string 4 time))
                         (fraction #f)
                         (fraction-precision #f))
                    (when frac-string
                      ;; Remove trailing zeroes.
                      (set! frac-string
                            (replace-regexp-in-string "0+\\'" "" frac-string))
                      (when (length> frac-string 0)
                        (set! fraction (string-to-number frac-string))
                        (set! fraction-precision (string-length frac-string))))
                    (when (and fraction (eq? form #t))
                      (cond
                       ;; Sub-second time.
                       (second
                        (set! second
                              (cons (+ (* second (expt 10 fraction-precision))
                                       fraction)
                                    (expt 10 fraction-precision))))
                       ;; Fractional minute.
                       (minute
                        (set! second (iso8601--decimalize fraction 60)))
                       (hour
                        ;; Fractional hour.
                        (set! minute (iso8601--decimalize fraction 60)))))
                    (iso8601--decoded-time
                     ':hour hour
                     ':minute (or minute 0)
                     ':second (or second 0)
                     ':dst (iso8601--zone-dst zone)
                     ':zone (and zone
                                (* 60 (iso8601-parse-zone zone))))))))))

    (define (iso8601--decimalize fraction base)
      ;; `iso8601.el:292'. `(log FRACTION 10)` is Guile's one-argument
      ;; logarithm over the two, and `float` is `inexact`.
      ;;--------------------------------------------------------------
      (round (* base (/ (inexact fraction)
                        (expt 10 (+ 1 (truncate (/ (log fraction)
                                                   (log 10)))))))))

    (define (iso8601-parse-zone string)
      "Parse STRING, which should be an ISO 8601 time zone.
Return the number of minutes."
      ;; `iso8601.el:297`.
      ;;--------------------------------------------------------------
      (if (not (iso8601--match iso8601--zone-match string))
          (error "wrong-type-argument ~s" string)
          (if (match-string 2 string)
              ;; HH:MM-ish.
              (let ((hour (string-to-number (match-string 3 string)))
                    (minute (if (match-string 4 string)
                                (string-to-number (match-string 4 string))
                                #f)))
                (* (if (string=? (match-string 2 string) "-") -1 1)
                   (+ (* hour 60) (or minute 0))))
              ;; "Z".
              0)))

    (define (iso8601-valid-p string)
      "Say whether STRING is a valid ISO 8601 representation."
      (iso8601--match iso8601--combined-match string))

    (define (iso8601-parse-duration string)
      "Parse ISO 8601 durations on the form P3Y6M4DT12H30M5S."
      ;; `iso8601.el:329`.
      ;;--------------------------------------------------------------
      (cond
       ((and (iso8601--match iso8601--duration-full-match string)
             ;; Just a "P" isn't valid; there has to be at least one
             ;; element, like P1M.
             (> (string-length (match-string 0 string)) 2))
        (iso8601--decoded-time ':year (or (match-string 1 string) 0)
                               ':month (or (match-string 2 string) 0)
                               ':day (or (match-string 3 string) 0)
                               ':hour (or (match-string 5 string) 0)
                               ':minute (or (match-string 6 string) 0)
                               ':second (or (match-string 7 string) 0)))
       ;; PnW: Weeks.
       ((iso8601--match iso8601--duration-week-match string)
        (let ((weeks (string-to-number (match-string 1 string))))
          ;; Does this make sense?  Hm...
          (iso8601--decoded-time ':day (* weeks 7))))
       ;; P<date>T<time>
       ((iso8601--match iso8601--duration-combined-match string)
        (iso8601-parse (substring string 1)))
       (else (error "wrong-type-argument ~s" string))))

    (define (iso8601-parse-interval string)
      "Parse ISO 8601 intervals."
      ;; `iso8601.el:349`.
      ;;--------------------------------------------------------------
      (let ((bits (split-string string "/"))
            (start #f) (end #f) (duration #f))
        (if (not (= (length bits) 2))
            (error "wrong-type-argument ~s" string)
            ;; The intervals may be an explicit start/end times, or
            ;; either a start or an end, and an accompanying duration.
            (cond
             ((and (string-match "\\`P" (car bits))
                   (iso8601-valid-p (cadr bits)))
              (set! duration (iso8601-parse-duration (car bits)))
              (set! end (iso8601-parse (cadr bits))))
             ((and (string-match "\\`P" (cadr bits))
                   (iso8601-valid-p (car bits)))
              (set! duration (iso8601-parse-duration (cadr bits)))
              (set! start (iso8601-parse (car bits))))
             ((and (iso8601-valid-p (car bits))
                   (iso8601-valid-p (cadr bits)))
              (set! start (iso8601-parse (car bits)))
              (set! end (iso8601-parse (cadr bits))))
             (else (error "wrong-type-argument ~s" string))))
        (unless end
          (set! end (decoded-time-add start duration)))
        (unless start
          (set! start (decoded-time-add
                       end
                       ;; We negate the duration so that we get a
                       ;; subtraction.
                       (mapcar (lambda (elem)
                                 (if (number? elem) (- elem) elem))
                               duration))))
        (list start end
              (or duration
                  ;; FIXME: Support subseconds.
                  ;; FIXME: It makes no sense to decode a time
                  ;; difference according to (decoded-time-zone end), or
                  ;; according to any other time zone for that matter.
                  (decode-time (time-subtract (iso8601--encode-time end)
                                              (iso8601--encode-time start))
                               (or (decoded-time-zone end) 0)
                               'integer)))))

    (define (iso8601--match regexp string)
      (string-match (concat "\\`" regexp "\\'") string))

    (define (iso8601--value elem . rest)
      (let ((default (if (pair? rest) (car rest) #f)))
        (if (string? elem)
            (string-to-number elem)
            (if (%nil? elem) default elem))))

    (define (iso8601--decoded-time . kwargs)
      ;; `iso8601.el:387'. `cl-defun`'s keywords are data (`':year') at
      ;; the call sites; DST defaults to -1 and ZONE to nil.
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
        (list (iso8601--value second)
              (iso8601--value minute)
              (iso8601--value hour)
              (iso8601--value day)
              (iso8601--value month)
              (iso8601--value year)
              #f
              dst
              zone)))

    (define (iso8601--encode-time time)
      "Like `encode-time', but fill in nil values in TIME."
      (encode-time (decoded-time-set-defaults (copy-sequence time))))
  ))
