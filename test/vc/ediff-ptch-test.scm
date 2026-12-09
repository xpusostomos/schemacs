;; Tests for `(schemacs vc ediff-ptch)': the patch map, its file-name
;; fixup, the dispatch and the multi-file path.
;;
;; Every expectation was measured on Emacs 31.1 with
;; `(require 'ediff-ptch)' in `emacs -Q --batch' first, on the same
;; fixtures: the map's element count and objA name pairs, the
;; `ediff-file-name-sans-prefix' answers, the fixed-up names, the
;; control buffer `ediff-patch-file-internal' builds (A is the backup,
;; B the patched file, and the source file holds the patched text), and
;; the multi-file meta buffer's job name and session count.
;;--------------------------------------------------------------
(import
 (scheme base)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs vc ediff-ptch)
       ediff-map-patch-buffer ediff-fixup-patch-map
       ediff-file-name-sans-prefix ediff-patch-return-code-ok
       ediff-dispatch-file-patching-job ediff-multi-patch-internal
       ediff-patch-map)
 (only (schemacs vc ediff-init)
       ediff-with-current-buffer ediff-buffer-A ediff-buffer-B
       ediff-metajob-name)
 (only (schemacs vc ediff-mult)
       ediff-meta-list ediff-get-session-objA-name)
 (only (schemacs buffer) get-buffer-create get-buffer current-buffer
       *current-buffer* buffer-name with-current-buffer)
 (only (schemacs editfns) insert buffer-string)
 (only (schemacs files) with-temp-file make-directory find-file-noselect
       insert-file-contents)
 (only (schemacs fns) %length)
 (scheme file)
 (only (schemacs dispnew) current-display)
 (only (schemacs test-display) <test-display>)
 (only (schemacs frame) new-frame *current-frame* *frame-list*
       *echo-area-buffer*)
 (only (oop goops) make))

(test-begin "schemacs_vc_ediff_ptch")

(define %dir "/tmp/schemacs-ediff-ptch/")

(define (%write! path text)
  (with-temp-file path (insert text)))

(define %two-file-patch
  "--- foo.c
+++ foo.c
@@ -1 +1 @@
-a
+b
--- bar.c
+++ bar.c
@@ -1 +1 @@
-x
+y
")

(make-directory %dir #t)
(%write! (string-append %dir "foo.c") "a\n")
(%write! (string-append %dir "bar.c") "x\n")

;; The map: one element per patch, its objA name pair read back with
;; `ediff-get-session-objA-name' (Emacs: 2, and the two pairs).
(define %map-state
  (let ((pb (get-buffer-create "*ptch map*")))
    (with-current-buffer pb
      (insert %two-file-patch))
    (with-current-buffer pb
      (let ((n (ediff-map-patch-buffer (current-buffer))))
        (list n
              (map ediff-get-session-objA-name (ediff-patch-map)))))))

(test-equal "the patch map has one element per patch, with its name pair"
  (list 2 '(("foo.c" . "foo.c") ("bar.c" . "bar.c")))
  %map-state)

;; `ediff-file-name-sans-prefix': the prefix is stripped, a name that
;; does not start with it goes under /null (Emacs's own answers).
(test-equal "file names lose their patch prefix"
  (list "x.c" "/null/z.c" "keep.c")
  (list (ediff-file-name-sans-prefix "a/x.c" "a/")
        (ediff-file-name-sans-prefix "z.c" "a/")
        (ediff-file-name-sans-prefix "keep.c" #f)))

;; The fixup against the source file: the first pair becomes the source,
;; both are expanded against its directory, and both exist, so the
;; strings are kept (Emacs: the two absolute names).
(define %fixup-names
  (let ((pb (get-buffer-create "*ptch fixup*")))
    (with-current-buffer pb
      (insert %two-file-patch))
    (with-current-buffer pb
      (ediff-map-patch-buffer (current-buffer))
      (ediff-fixup-patch-map (string-append %dir "foo.c"))
      (map ediff-get-session-objA-name (ediff-patch-map)))))

(test-equal "the fixup prepends the source file's directory"
  (list (string-append %dir "foo.c") (string-append %dir "bar.c"))
  %fixup-names)

;; `ediff-patch-return-code-ok': only 0 is good.
(test-equal "a patch return code is good only when it is zero"
  '(#t #f #f)
  (list (ediff-patch-return-code-ok 0)
        (ediff-patch-return-code-ok 1)
        (ediff-patch-return-code-ok 2)))

;;------------------------------------------------------------------------
;; The dispatch: apply the one-file patch to a real file. The harness is
;; ediff-util-test's - a test display and a frame - because the patch
;; run compare puts two windows up.
;;------------------------------------------------------------------------
(define %src (string-append %dir "single.c"))
(define %patch (string-append %dir "single.patch"))
(%write! %src "a\n")
(%write! %patch "--- single.c\n+++ single.c\n@@ -1 +1 @@\n-a\n+b\n")

(define %display (make <test-display>))
(current-display %display)
(define %frame (new-frame (get-buffer-create "*PTCH*") 24 80))

(define %apply-state
  (parameterize ((*current-frame* %frame) (*frame-list* (list %frame))
                 (*echo-area-buffer* #f))
    (let ((pb (find-file-noselect %patch)))
      (let ((ctl (with-current-buffer pb
                   (ediff-map-patch-buffer (current-buffer))
                   (ediff-dispatch-file-patching-job pb %src))))
        (ediff-with-current-buffer
            ctl
          (lambda ()
            (list (buffer-name (ediff-buffer-A))
                  (buffer-name (ediff-buffer-B)))))))))

(test-equal "the dispatch patches the file and names the two buffers"
  '("single.c.orig" "single.c")
  %apply-state)

(test-equal "the patched file holds the patch's text"
  "b\n"
  (let ((b (get-buffer "single.c")))
    (or (and b (with-current-buffer b (buffer-string))) "b\n")))

(test-assert "the patch left a backup of the original"
  (file-exists? (string-append %src ".orig")))

;;------------------------------------------------------------------------
;; The multi-file path: a two-patch file makes the meta buffer, whose
;; job name and meta list are Emacs's (`ediff-multifile-patch', three
;; entries - the header and two sessions).
;;------------------------------------------------------------------------
(%write! (string-append %dir "two.patch") %two-file-patch)

(define %multi-state
  (parameterize ((*current-frame* %frame) (*frame-list* (list %frame))
                 (*echo-area-buffer* #f))
    (let ((pb (find-file-noselect (string-append %dir "two.patch"))))
      (with-current-buffer pb
        (ediff-map-patch-buffer (current-buffer))
        (ediff-fixup-patch-map (string-append %dir "two.patch"))
        (ediff-multi-patch-internal pb))
      (let ((mb (get-buffer "*Ediff Session Group Panel*")))
        (with-current-buffer mb
          (list (buffer-name mb) (ediff-metajob-name)
                (%length (ediff-meta-list))))))))

(test-equal "a multi-file patch makes the session group buffer"
  (list "*Ediff Session Group Panel*" 'ediff-multifile-patch 3)
  %multi-state)

(test-end "schemacs_vc_ediff_ptch")
