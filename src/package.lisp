(defpackage #:app-package-backend-pwa
  (:use #:cl #:app-package-protocol)
  (:export #:pwa-backend #:make-pwa-backend
           ;; text as data
           #:web-manifest #:index-page #:worker-script #:page-script
           #:service-worker #:response-headers))
