;; Tests for `(schemacs net tramp-cache)' - GNU Emacs's
;; `lisp/net/tramp-cache.el'.

(import (scheme base) (scheme write)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (only (schemacs fns)
              make-hash-table puthash gethash remhash hash-table-count
              string-search)
        (only (schemacs core subr-x) hash-table-keys)
        (only (schemacs subr) with-temp-buffer ignore-errors)
        (only (schemacs buffer) with-current-buffer)
        (only (schemacs editfns) buffer-string propertize)
        (only (schemacs textprop) get-text-property)
        (only (schemacs files)
              delete-file file-exists-p insert-file-contents
              *remote-file-name-inhibit-cache*)
        (only (schemacs timefns)
              current-time time-subtract time-less-p)
        (only (schemacs lread) read-from-string)
        (only (schemacs net tramp-message)
              make-tramp-file-name tramp-file-name-p tramp-null-hop
              tramp-file-name-localname tramp-file-name-user
              tramp-file-name-host *tramp-verbose*)
        (only (schemacs net trampver) tramp-version)
        (only (schemacs net tramp-cache)
              tramp-cache-data tramp-cache-version tramp-cache-undefined
              tramp-cache-data-changed
              *tramp-connection-properties* *tramp-persistency-file-name*
              tramp-get-hash-table
              tramp-get-file-property tramp-set-file-property
              tramp-file-property-p tramp-flush-file-property
              tramp-flush-file-upper-properties tramp-flush-file-properties
              tramp-flush-directory-properties
              with-tramp-file-property with-tramp-saved-file-property
              with-tramp-saved-file-properties
              tramp-get-connection-property tramp-set-connection-property
              tramp-connection-property-p tramp-flush-connection-property
              tramp-flush-connection-properties
              with-tramp-connection-property
              with-tramp-saved-connection-property
              with-tramp-saved-connection-properties
              tramp-cache-print tramp-list-connections
              tramp-dump-connection-properties
              *tramp-completion-use-cache*
              tramp-parse-connection-properties
              *tramp-cache-read-persistent-data*))

(test-begin "schemacs_net_tramp_cache")

(define (fresh-vec method host)
  (make-tramp-file-name ':method method ':host host ':localname #f))

(define (contains-string? haystack needle)
  (let loop ((i 0))
    (cond ((> (+ i (string-length needle)) (string-length haystack)) #f)
          ((string=? (substring haystack i (+ i (string-length needle)))
                     needle)
           #t)
          (else (loop (+ i 1))))))

(parameterize ((*tramp-verbose* 0)
               (*remote-file-name-inhibit-cache* 10)
               (*tramp-connection-properties* '())
               (*tramp-completion-use-cache* #t))
  ;; The cache version is initialized when the library loads.
  (test-equal "the cache version is initialized at load"
    tramp-version
    (tramp-get-connection-property tramp-cache-version "tramp-version"))

  (let ((v (fresh-vec "ssh" "cachehost1")))
    (test-equal "a missing file property answers DEFAULT"
      "dflt"
      (tramp-get-file-property v "/tmp/tc-f1" "foo" "dflt"))
    (test-equal "set-file-property answers the value"
      42
      (tramp-set-file-property v "/tmp/tc-f1" "foo" 42))
    (test-equal "the file property is cached per file"
      (list 42 #t "dflt")
      (list (tramp-get-file-property v "/tmp/tc-f1" "foo")
            (tramp-file-property-p v "/tmp/tc-f1" "foo")
            (tramp-get-file-property v "/tmp/tc-f1" "bar" "dflt")))

    ;; Expiry, measured against Emacs 31.1's `tramp-get-file-property'.
    (test-equal "a numeric expiry within range uses the cache"
      42
      (parameterize ((*remote-file-name-inhibit-cache* 10))
        (tramp-get-file-property v "/tmp/tc-f1" "foo" "dflt")))
    (test-equal "nil never expires"
      42
      (parameterize ((*remote-file-name-inhibit-cache* #f))
        (tramp-get-file-property v "/tmp/tc-f1" "foo" "dflt")))
    (test-equal "t never uses the cache"
      "dflt"
      (parameterize ((*remote-file-name-inhibit-cache* #t))
        (tramp-get-file-property v "/tmp/tc-f1" "foo" "dflt")))
    (test-equal "an old numeric expiry is stale"
      "dflt"
      (parameterize ((*remote-file-name-inhibit-cache* -100))
        (tramp-get-file-property v "/tmp/tc-f1" "foo" "dflt")))
    (test-equal "a timestamp older than the cache entry uses it"
      42
      (let ((old (time-subtract (current-time) 100)))
        (parameterize ((*remote-file-name-inhibit-cache* old))
          (tramp-get-file-property v "/tmp/tc-f1" "foo" "dflt"))))

    (test-equal "flush removes one property"
      '(#f "other")
      (begin
        (tramp-set-file-property v "/tmp/tc-f1" "keep" "other")
        (tramp-flush-file-property v "/tmp/tc-f1" "foo")
        (list (tramp-file-property-p v "/tmp/tc-f1" "foo")
              (tramp-get-file-property v "/tmp/tc-f1" "keep" "dflt"))))

    (test-equal "a relative file name makes the key undefined"
      '(9 #f)
      (list
       (tramp-set-file-property v "relative" "x" 9)
       (tramp-get-hash-table tramp-cache-undefined)))

    (test-equal "with-tramp-file-property caches the body's value"
      '(99 1 99 1)
      (let ((n 0))
        (list
         (with-tramp-file-property v "/tmp/tc-w" "p" (set! n (+ n 1)) 99)
         n
         (with-tramp-file-property v "/tmp/tc-w" "p" (set! n (+ n 1)) 100)
         n)))

    (test-equal "with-tramp-saved-file-property restores the entry"
      99
      (begin
        (with-tramp-saved-file-property v "/tmp/tc-w" "p"
          (tramp-set-file-property v "/tmp/tc-w" "p" 5))
        (tramp-get-file-property v "/tmp/tc-w" "p")))

    (test-equal "with-tramp-saved-file-properties restores a list"
      (list 99 "a")
      (begin
        (tramp-set-file-property v "/tmp/tc-w" "q" "a")
        (with-tramp-saved-file-properties v "/tmp/tc-w" '("p" "q")
          (tramp-set-file-property v "/tmp/tc-w" "p" 6)
          (tramp-set-file-property v "/tmp/tc-w" "q" "b"))
        (list (tramp-get-file-property v "/tmp/tc-w" "p")
              (tramp-get-file-property v "/tmp/tc-w" "q"))))))

  ;; Connection properties.
  (let ((v (fresh-vec "ssh" "cachehost2")))
    (test-equal "a missing connection property answers DEFAULT"
      "d"
      (tramp-get-connection-property v "cp" "d"))
    (test-equal "set-connection-property answers the value"
      7
      (tramp-set-connection-property v "cp" 7))
    (test-equal "the connection property is there"
      (list 7 #t)
      (list (tramp-get-connection-property v "cp")
            (tramp-connection-property-p v "cp")))
    (test-equal "flush-connection-property removes it"
      #f
      (begin
        (tramp-flush-connection-property v "cp")
        (tramp-connection-property-p v "cp")))
    (test-equal "with-tramp-connection-property caches the body's value"
      '(11 1 11 1)
      (let ((n 0))
        (list
         (with-tramp-connection-property v "cw"
           (set! n (+ n 1)) 11)
         n
         (with-tramp-connection-property v "cw"
           (set! n (+ n 1)) 12)
         n)))
    (test-equal "with-tramp-saved-connection-property restores a missing entry"
      #f
      (begin
        (with-tramp-saved-connection-property v "cw2"
          (tramp-set-connection-property v "cw2" 9))
        (tramp-connection-property-p v "cw2")))
    (test-equal "with-tramp-saved-connection-properties restores entries"
      '(11 #f)
      (begin
        (with-tramp-saved-connection-properties v '("cw" "cw2")
          (tramp-set-connection-property v "cw" 1)
          (tramp-set-connection-property v "cw2" 2))
        (list (tramp-get-connection-property v "cw")
              (tramp-connection-property-p v "cw2"))))
    (test-equal "flush-connection-properties removes the whole connection"
      "missing"
      (let ((w (fresh-vec "ssh" "cachehost2b")))
        (tramp-set-connection-property w "a" 1)
        (tramp-flush-connection-properties w)
        (tramp-get-connection-property w "a" "missing"))))

  ;; Static connection properties, from a fresh key.
  (let ((v (fresh-vec "static" "cachehost3")))
    (parameterize ((*tramp-connection-properties*
                    (list (list "\\`/static:" "static" 123))))
      (test-equal "tramp-connection-properties initializes a fresh connection"
        (list 123 #t)
        (list (tramp-get-connection-property v "static")
              (tramp-connection-property-p v "static"))))
    ;; The stored key carries the `tramp-default' property, as Emacs's does.
    (let ((hash (tramp-get-hash-table v)))
      (test-assert "the static property is marked tramp-default"
        (let loop ((ks (hash-table-keys hash)))
          (cond ((null? ks) #f)
                ((and (string? (car ks))
                      (equal? (car ks) "static")
                      (get-text-property 0 'tramp-default (car ks)))
                 #t)
                (else (loop (cdr ks))))))))

  ;; Listing connections.
  (let ((v (fresh-vec "ssh" "listhost")))
    (tramp-set-connection-property v " connected" #t)
    (test-assert "tramp-list-connections finds the connected connection"
      (let loop ((ls (tramp-list-connections)))
        (cond ((null? ls) #f)
              ((equal? (car ls) v) #t)
              (else (loop (cdr ls))))))
    (tramp-set-file-property v "/tmp/with-local" "x" 1)
    ;; A key that has a localname is a file property key, not a connection.
    (test-assert "a key with a localname is not listed as a connection"
      (let loop ((ls (tramp-list-connections)))
        (cond ((null? ls) #t)
              ((and (tramp-file-name-p (car ls))
                    (equal? (tramp-file-name-host (car ls)) "listhost")
                    (tramp-file-name-localname (car ls)))
               #f)
              (else (loop (cdr ls)))))))

  ;; Printing.
  (test-equal "tramp-cache-print prints a string table as Emacs does"
    "(\"a\" \"b\")"
    (let ((h (make-hash-table ':test equal?)))
      (puthash "a" "b" h)
      (tramp-cache-print h)))

  ;; Undefined key.
  (test-equal "tramp-cache-undefined reads defaults and writes nothing"
    '(5 8 #f #f)
    (list (tramp-get-file-property tramp-cache-undefined "/x" "p" 5)
          (tramp-set-file-property tramp-cache-undefined "/x" "p" 8)
          (tramp-get-hash-table tramp-cache-undefined)
          (tramp-file-property-p tramp-cache-undefined "/x" "p")))

  ;; Completion properties.
  (let ((v (fresh-vec "ssh" "cachehost4")))
    (tramp-set-connection-property v " connected" #t)
    (test-assert "tramp-parse-connection-properties lists user/host pairs"
      (let loop ((ls (tramp-parse-connection-properties "ssh")))
        (cond ((null? ls) #f)
              ((equal? (car ls) (list #f "cachehost4")) #t)
              (else (loop (cdr ls)))))))

  ;; The read-persistent-data default: with an init file user it is true.
  (test-assert "tramp-cache-read-persistent-data is a parameter"
    (procedure? *tramp-cache-read-persistent-data*))

  ;; Dumping the persistency file.
  (let* ((path "/tmp/schemacs-tramp-cache-test-persistency")
         (old (*tramp-persistency-file-name*))
         (v (make-tramp-file-name ':method "dumphost" ':host "dh"
                                  ':localname #f)))
    (when (file-exists-p path) (delete-file path))
    (tramp-set-connection-property v "saved-prop" "keepme")
    (tramp-set-connection-property v " secret" "ephem-value")
    (tramp-set-connection-property
     v (propertize "defprop" 'tramp-default #t) "default-value")
    (*tramp-persistency-file-name* path)
    (tramp-dump-connection-properties)
    (let ((content
           (with-temp-buffer
             (insert-file-contents path)
             (buffer-string))))
      (test-assert "the persistency file is written with the header"
        (contains-string? content "lisp-data"))
      (test-assert "the saved property is in the file"
        (contains-string? content "saved-prop"))
      (test-assert "an ephemeral property is not saved"
        (not (contains-string? content "ephem-value")))
      (test-assert "a tramp-default property is not saved"
        (not (contains-string? content "defprop")))
      ;; Read the dumped form back with the Scheme reader.
      (let ((datum (car (read-from-string content))))
        (test-assert "the dumped data reads back as a list of entries"
          (pair? datum))))
    (when (file-exists-p path) (delete-file path))
    (*tramp-persistency-file-name* old)))

(test-end "schemacs_net_tramp_cache")
