(define-library (schemacs calendar parse-time)
  ;; GNU Emacs's `lisp/calendar/parse-time.el' (`parse-time.el:1-229'),
  ;; ported whole in the file's order.
  ;;
  ;; `parse-time-string` tries `iso8601-parse` first and falls back to
  ;; the token/rules parser for an RFC 822-style string (the C's
  ;; `condition-case` catches `wrong-type-argument`). The rules run
  ;; against two dynamic variables - Emacs's `parse-time-elt` and
  ;; `parse-time-val` `defvar`s - which are parameters here, as the
  ;; convention requires for anything an Elisp `let`-binds.
  ;;
  ;; **Named departures**: the rule predicate that names an alist by a
  ;; *symbol* (`parse-time-weekdays`, `parse-time-months`,
  ;; `parse-time-zoneinfo`) is resolved by `%parse-time-alist`; there
  ;; is no `symbol-value` for a library binding. `(setf (nth N TIME))`
  ;; is `%set-nth!` (the tree's `gv` has no `nth` place). The
  ;; `wrong-type-argument` catch is a message test, because this tree
  ;; has one error condition.

  (import
    (scheme base)
    (scheme char)
    (only (guile) string-index)
    (only (schemacs casefiddle) downcase)
    (only (schemacs fns) nreverse nth)
    (only (schemacs core cl-lib) cl-parse-integer)
    (only (schemacs timefns) encode-time)
    (only (schemacs calendar time-date) *parse-time-string-function*)
    (only (schemacs calendar iso8601) iso8601-parse))

  (export parse-time-string-chars parse-time-tokenize parse-time-months
          parse-time-weekdays parse-time-zoneinfo parse-time-rules
          *parse-time-elt* *parse-time-val* parse-time-string
          parse-iso8601-time-string)

  (begin

    (define *parse-time-elt* (make-parameter #f))
    (define *parse-time-val* (make-parameter #f))
    ;; `(defvar parse-time-elt)`/`(defvar parse-time-val)` are the
    ;; Emacs names of these two, `let`-bound by `parse-time-string`.

    (define (parse-time-string-chars char)
      ;; `parse-time.el:38'. Emacs's CHAR is a character *code* and the
      ;; answers are the codes ?a, ?0, 1, -1 and ?d; this tree's
      ;; characters are objects, so the answer is the marking
      ;; character itself.
      ;;--------------------------------------------------------------
      (cond ((char<=? #\a char #\z) #\a)
            ((char<=? #\0 char #\9) #\0)
            ((char=? char #\+) #\+)
            ((char=? char #\-) #\-)
            ((char=? char #\:) #\:)
            (else #f)))

    (define (parse-time-tokenize string)
      "Tokenize STRING into substrings.
Each substring is a run of 'valid' characters, i.e., lowercase
letters, digits, plus or minus signs or colons."
      ;; `parse-time.el:42'.
      ;;--------------------------------------------------------------
      (let ((start #f)
            (end (string-length string))
            (all-digits #f)
            (list '())
            (index 0)
            (c #f))
        (let loop ()
          (when (< index end)
            ;; Skip invalid characters.
            (let skip ()
              (when (and (< index end)
                         (begin
                           (set! c (parse-time-string-chars
                                    (string-ref string index)))
                           (not c)))
                (set! index (+ index 1))
                (skip)))
            (set! start index)
            (set! all-digits (eqv? c #\0))
            ;; Scan valid characters.
            (let scan ()
              (set! index (+ index 1))
              (when (and (< index end)
                         (begin
                           (set! c (parse-time-string-chars
                                    (string-ref string index)))
                           c))
                (set! all-digits (and all-digits (eqv? c #\0)))
                (scan)))
            (when (<= index end)
              (set! list (cons (if all-digits
                                   (cl-parse-integer string
                                                     ':start start
                                                     ':end index)
                                   (substring string start index))
                               list)))
            (loop)))
        (nreverse list)))

    (define parse-time-months
      '(("jan" . 1) ("feb" . 2) ("mar" . 3)
        ("apr" . 4) ("may" . 5) ("jun" . 6)
        ("jul" . 7) ("aug" . 8) ("sep" . 9)
        ("oct" . 10) ("nov" . 11) ("dec" . 12)
        ("january" . 1) ("february" . 2)
        ("march" . 3) ("april" . 4) ("june" . 6)
        ("july" . 7) ("august" . 8)
        ("september" . 9) ("october" . 10)
        ("november" . 11) ("december" . 12)))
    (define parse-time-weekdays
      '(("sun" . 0) ("mon" . 1) ("tue" . 2)
        ("wed" . 3) ("thu" . 4) ("fri" . 5)
        ("sat" . 6) ("sunday" . 0) ("monday" . 1)
        ("tuesday" . 2) ("wednesday" . 3)
        ("thursday" . 4) ("friday" . 5)
        ("saturday" . 6)))
    (define parse-time-zoneinfo
      `(("z" 0) ("ut" 0) ("gmt" 0)
        ("pst" ,(* -8 3600)) ("pdt" ,(* -7 3600) t)
        ("mst" ,(* -7 3600)) ("mdt" ,(* -6 3600) t)
        ("cst" ,(* -6 3600)) ("cdt" ,(* -5 3600) t)
        ("est" ,(* -5 3600)) ("edt" ,(* -4 3600) t))
      ;; ^ "List of some RFC 822 (or later) alphabetic time zones. ...
      ;; RFC 2822 (or later) says that the ABBRs are obsolete, and an
      ;; ABBR like 'PST' retains its circa 1970 meaning even if
      ;; legislation changes Pacific time."
      )

    (define (%parse-time-alist symbol)
      ;; The `symbol-value` of the rule's naming predicate. The three
      ;; names are the file's own `defvar`s, so the table is the whole
      ;; of what a rule can name.
      ;;--------------------------------------------------------------
      (cond ((eq? symbol 'parse-time-weekdays) parse-time-weekdays)
            ((eq? symbol 'parse-time-months) parse-time-months)
            ((eq? symbol 'parse-time-zoneinfo) parse-time-zoneinfo)
            (else #f)))

    (define (%set-nth! list n value)
      ;; `(setf (nth N LIST) VALUE)` - `gv` has no `nth` place here.
      ;;--------------------------------------------------------------
      (let loop ((tail list) (i n))
        (if (or (not (pair? tail)) (< i 0))
            (error "Wrong type argument: listp, ~a" list)
            (if (= i 0)
                (begin (set-car! tail value) value)
                (loop (cdr tail) (- i 1))))))

    (define parse-time-rules
      (list
       (list '(6) 'parse-time-weekdays)
       (list '(3) '(1 31))
       (list '(4) 'parse-time-months)
       (list '(5) '(100))
       (list '(2 1 0)
             (lambda ()
               (and (string? (*parse-time-elt*))
                    (= (string-length (*parse-time-elt*)) 8)
                    (= (char->integer (string-ref (*parse-time-elt*) 2))
                       (char->integer #\:))
                    (= (char->integer (string-ref (*parse-time-elt*) 5))
                       (char->integer #\:))))
             #(0 2) #(3 5) #(6 8))
       (list '(8 7) 'parse-time-zoneinfo
             (lambda () (car (*parse-time-val*)))
             ;; Emacs's `(cadr val)` on a one-element entry is nil; the
             ;; tree's `cadr` raises, so the nil is explicit.
             (lambda () (let ((v (*parse-time-val*)))
                          (and (pair? (cdr v)) (cadr v)))))
       (list '(8)
             (lambda ()
               (and (string? (*parse-time-elt*))
                    (= 5 (string-length (*parse-time-elt*)))
                    (or (char=? (string-ref (*parse-time-elt*) 0) #\+)
                        (char=? (string-ref (*parse-time-elt*) 0) #\-))))
             (lambda ()
               (* 60 (+ (cl-parse-integer (*parse-time-elt*) ':start 3 ':end 5)
                        (* 60 (cl-parse-integer (*parse-time-elt*)
                                                ':start 1 ':end 3)))
                  (if (char=? (string-ref (*parse-time-elt*) 0) #\-) -1 1))))
       (list '(5 4 3)
             (lambda ()
               (and (string? (*parse-time-elt*))
                    (= (string-length (*parse-time-elt*)) 10)
                    (= (char->integer (string-ref (*parse-time-elt*) 4))
                       (char->integer #\-))
                    (= (char->integer (string-ref (*parse-time-elt*) 7))
                       (char->integer #\-))))
             #(0 4) #(5 7) #(8 10))
       (list '(2 1 0)
             (lambda ()
               (and (string? (*parse-time-elt*))
                    (= (string-length (*parse-time-elt*)) 5)
                    (= (char->integer (string-ref (*parse-time-elt*) 2))
                       (char->integer #\:))))
             #(0 2) #(3 5) (lambda () 0))
       (list '(2 1 0)
             (lambda ()
               (and (string? (*parse-time-elt*))
                    (= (string-length (*parse-time-elt*)) 4)
                    (= (char->integer (string-ref (*parse-time-elt*) 1))
                       (char->integer #\:))))
             #(0 1) #(2 4) (lambda () 0))
       (list '(2 1 0)
             (lambda ()
               (and (string? (*parse-time-elt*))
                    (= (string-length (*parse-time-elt*)) 7)
                    (= (char->integer (string-ref (*parse-time-elt*) 1))
                       (char->integer #\:))))
             #(0 1) #(2 4) #(5 7))
       (list '(5) '(50 110) (lambda () (+ 1900 (*parse-time-elt*))))
       (list '(5) '(0 49) (lambda () (+ 2000 (*parse-time-elt*)))))
      ;; ^ `(slots predicate extractor...)` (`parse-time.el:127').
      )

    (define (%nil? v) (or (not v) (null? v)))

    (define (%wrong-type-argument? e)
      (and (error-object? e)
           (let ((m (error-object-message e)))
             (and (string? m)
                  (>= (string-length m) 19)
                  (string=? (substring m 0 19) "wrong-type-argument")))))

    (define (%parse-time-slot-value this rest-rules)
      ;; The value one slot of a matching rule takes: an extractor from
      ;; the rule (a `[START END]` vector or a thunk), or the value the
      ;; predicate already chose when the rule has no extractors left.
      ;;--------------------------------------------------------------
      (if (pair? rest-rules)
          (if (vector? this)
              (cl-parse-integer (*parse-time-elt*)
                                ':start (vector-ref this 0)
                                ':end (vector-ref this 1))
              (this))
          (*parse-time-val*)))

    (define (parse-time-string string . rest)
      "Parse the time in STRING into (SEC MIN HOUR DAY MON YEAR DOW DST TZ)."
      ;; `parse-time.el:190'.
      ;;--------------------------------------------------------------
      (let ((form (if (pair? rest) (car rest) #f)))
        (guard (e (#t
                   (if (not (%wrong-type-argument? e))
                       (raise e)
                       (let ((time (list #f #f #f #f #f #f #f -1 #f))
                             (temp (parse-time-tokenize (downcase string))))
                         (let loop ()
                           (when (pair? temp)
                             (let ((rules parse-time-rules))
                               (parameterize ((*parse-time-elt* (car temp)))
                                 (set! temp (cdr temp))
                                 (let rule-loop ()
                                   (when (pair? rules)
                                     (let* ((rule (car rules))
                                            (slots (car rule))
                                            (predicate (cadr rule))
                                            (rest-rules (cddr rule)))
                                       (set! rules (cdr rules))
                                       (if (nth (car slots) time)
                                           (rule-loop)
                                           (let ((val
                                                  (cond
                                                   ((and (pair? predicate)
                                                         (not (procedure? predicate)))
                                                    (and (number? (*parse-time-elt*))
                                                         (<= (car predicate)
                                                             (*parse-time-elt*))
                                                         (or (null? (cdr predicate))
                                                             (<= (*parse-time-elt*)
                                                                 (cadr predicate)))
                                                         (*parse-time-elt*)))
                                                   ((symbol? predicate)
                                                    (let ((cell (assoc (*parse-time-elt*)
                                                                       (%parse-time-alist predicate))))
                                                      (and cell (cdr cell))))
                                                   (else (predicate)))))
                                             (*parse-time-val* val)
                                             (if (%nil? val)
                                                 (rule-loop)
                                                 (let slot-loop ((slots slots)
                                                                 (rest-rules rest-rules))
                                                   (when (pair? slots)
                                                     (let* ((this (and (pair? rest-rules)
                                                                       (car rest-rules)))
                                                            (new-val
                                                             (%parse-time-slot-value
                                                              this rest-rules)))
                                                       (%set-nth! time (car slots) new-val)
                                                       (slot-loop
                                                        (cdr slots)
                                                        (and (pair? rest-rules)
                                                             (cdr rest-rules))))))))))))))
                           (loop)))
                         time))))
          (iso8601-parse string form))))

    (define (parse-iso8601-time-string date-string . rest)
      "Parse an ISO 8601 time string, such as 2020-01-15T16:12:21-08:00.
Fall back on parsing something resembling an RFC 822 (or later) date-time."
      ;; `parse-time.el:216`.
      ;;--------------------------------------------------------------
      (let ((form (if (pair? rest) (car rest) #f)))
        (let ((time (parse-time-string date-string form)))
          (when time
            (encode-time time)))))

    ;; `time-date.el`'s `date-to-time` reaches `parse-time-string`
    ;; through the seam it declares (`(autoload 'parse-time-string
    ;; "parse-time")`), because this library is the one above it.
    (*parse-time-string-function* parse-time-string)
  ))
