(in-package #:app-package-backend-pwa/tests)

(deftest what-a-backend-is
  (let ((backend (make-pwa-backend)))
    (ok (eq :pwa (backend-format backend)))
    (ok (equal "wasm32" (backend-architecture backend)))
    (ok (every (lambda (role) (stringp (role-directory backend nil role))) +payload-roles+)))
  (dolist (options '((:theme-color "red") (:background-color "#12345") (:display :window)
                     (:scripts "page.js") (:threads 0) (:precompressed (:zstd))
                     (:archive :tar) (:file-extensions (("text/csv")))
                     (:entry-function hello)))
    (ok (signals (apply #'make-pwa-backend options) 'type-error)
        (format nil "~S" options))))

(deftest what-cannot-be-expressed
  (with-fixture (dir bundle)
    (let* ((backend (make-pwa-backend :threads 4))
           (app (application
                 dir
                 :entry-points (list (make-entry-point :name "hello" :executable "app.mir"
                                                       :on-path t))
                 :desktop-entry (make-desktop-entry :autostart t :mime-types '("text/csv")
                                                    :url-schemes '("hello" "web+hello"))
                 :services (list (make-service :name "sync" :entry-point "hello"))
                 :requirements (list (make-requirement :format :deb :name "libc6"))
                 :hooks (list (make-hook :phase :post-install :shell :sh :script "true"))))
           (found (unsupported-features app backend)))
      (ok (equal '(:console-entry-point :commands-on-path :autostart :service-system-scope
                   :os-requirements :install-hooks :url-schemes :file-associations :threads)
                 (mapcar #'unsupported-feature-name found)))
      (flet ((reason (name)
               (unsupported-feature-reason
                (find name found :key #'unsupported-feature-name))))
        (ok (search "page of the application is open" (reason :service-system-scope)))
        (ok (search "hello:" (reason :url-schemes)))
        (ok (search "text/csv" (reason :file-associations)))
        (ok (search "headers" (reason :threads))))
      (ok (every (lambda (condition) (eq backend (unsupported-feature-backend condition)))
                 found))))
  (with-fixture (dir bundle)
    (ok (null (unsupported-features
               (application dir :desktop-entry
                            (make-desktop-entry :mime-types '("text/csv")
                                                :url-schemes '("web+hello" "mailto")))
               (make-pwa-backend :threads 4 :host-headers t
                                 :file-extensions '(("text/csv" ".csv")))))
        "threads on a host that sends the headers, and handlers a manifest can name")))
