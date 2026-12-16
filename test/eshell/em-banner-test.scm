;; Tests for `(schemacs eshell em-banner)': GNU Emacs's
;; `lisp/eshell/em-banner.el'.

(import (scheme base) (scheme write)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (only (oop goops) make)
        (only (schemacs test-display) <test-display>)
        (only (schemacs dispnew) current-display)
        (only (schemacs frame)
              new-frame *current-frame* *frame-list* *echo-area-buffer*
              frame-selected-window set-window-buffer!)
        (only (schemacs buffer) allocate-buffer set-buffer)
        (only (schemacs editfns) buffer-string)
        (only (schemacs eshell esh-mode) eshell-mode *eshell-non-interactive-p*)
        (only (schemacs eshell esh-module)
              *eshell-modules-list* *eshell-module-loading-messages*)
        (only (schemacs eshell em-banner)
              *eshell-banner-message* eshell-banner-load-hook
              eshell-banner-initialize)
        (only (schemacs custom) custom-variable-p))

(test-begin "schemacs_eshell_em_banner")

(test-equal "banner defaults"
  (list "Welcome to the Emacs shell\n\n" '())
  (list (*eshell-banner-message*) (eshell-banner-load-hook)))

(test-assert "banner message is a customizable option"
  (custom-variable-p '*eshell-banner-message*))

(test-equal "banner is not printed in non-interactive sessions"
  ""
  (let* ((td (make <test-display>)) (ed (allocate-buffer)))
    (parameterize ((current-display td))
      (let ((fr (new-frame ed 24 80)))
        (parameterize ((*current-frame* fr) (*frame-list* (list fr))
                       (*echo-area-buffer* #f) (*eshell-modules-list* '())
                       (*eshell-module-loading-messages* #f)
                       (*eshell-non-interactive-p* #t))
          (set-window-buffer! (frame-selected-window fr) ed)
          (set-buffer ed)
          (eshell-mode)
          (eshell-banner-initialize)
          (buffer-string))))))

(test-equal "banner is printed to an interactive eshell buffer"
  "Welcome to the Emacs shell\n\n"
  (let* ((td (make <test-display>)) (ed (allocate-buffer)))
    (parameterize ((current-display td))
      (let ((fr (new-frame ed 24 80)))
        (parameterize ((*current-frame* fr) (*frame-list* (list fr))
                       (*echo-area-buffer* #f) (*eshell-modules-list* '())
                       (*eshell-module-loading-messages* #f)
                       (*eshell-non-interactive-p* #f))
          (set-window-buffer! (frame-selected-window fr) ed)
          (set-buffer ed)
          (eshell-mode)
          (eshell-banner-initialize)
          (buffer-string))))))

(test-equal "custom banner message is used"
  "hello banner\n"
  (let* ((td (make <test-display>)) (ed (allocate-buffer)))
    (parameterize ((current-display td))
      (let ((fr (new-frame ed 24 80)))
        (parameterize ((*current-frame* fr) (*frame-list* (list fr))
                       (*echo-area-buffer* #f) (*eshell-modules-list* '())
                       (*eshell-module-loading-messages* #f)
                       (*eshell-non-interactive-p* #f)
                       (*eshell-banner-message* "hello banner\n"))
          (set-window-buffer! (frame-selected-window fr) ed)
          (set-buffer ed)
          (eshell-mode)
          (eshell-banner-initialize)
          (buffer-string))))))

(test-end)
