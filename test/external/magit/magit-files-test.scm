;; Tests for `(schemacs external magit magit-files)' tranche 1.
;; Every expectation measured on Emacs 31.1 with Magit 4.7.2 first.
(import
 (scheme base)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs external magit magit-files)
       magit--blob-buffer-name magit-find-file-noselect
       *magit--blob-cache-limit* *magit--blob-cache-timeout*
       *magit--blob-cache-interval* magit--blob-cache magit--blob-cache-put
       magit--blob-cache-remove magit--blob-cache-zap magit-find-blob-hook)
 (only (schemacs external magit magit-diff) *magit-find-file-noselect-function*)
 (only (schemacs buffer) allocate-buffer *current-buffer* current-buffer
       get-buffer-create with-current-buffer))

(test-begin "schemacs_external_magit_magit_files")

(test-equal "the blob buffer name is quote-wrapped and slash-substituted"
  '("/tmp/em-repo2/a/b.txt.~abc1234def~"
    " /tmp/em-repo2/a/b.txt.~abc1234def~")
  (list (magit--blob-buffer-name "abc1234def" "/tmp/em-repo2/a/b.txt")
        (magit--blob-buffer-name "abc1234def" "/tmp/em-repo2/a/b.txt" #t)))

(test-equal "the cache options keep their defaults"
  '(100 1800 600)
  (list (*magit--blob-cache-limit*) (*magit--blob-cache-timeout*)
        (*magit--blob-cache-interval*)))

(test-assert "the find-file-noselect seam is installed"
  (eq? (*magit-find-file-noselect-function*) magit-find-file-noselect))

(test-equal "putting and removing a buffer in the cache"
  '(1 0)
  (let ((b (get-buffer-create "*blob-test*")))
    (magit--blob-cache-put b)
    (let ((after-put (length magit--blob-cache)))
      (magit--blob-cache-remove b)
      (list after-put (length magit--blob-cache)))))

(test-end)
