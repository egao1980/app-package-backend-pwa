(in-package #:app-package-backend-pwa)

;;; What a web application cannot do, and why.

(defmethod backend-capabilities ((backend pwa-backend))
  '(:gui-entry-point :icons :desktop-entry :file-associations :url-schemes))

(defparameter *reasons*
  (let ((service "a worker lives only while a page of the application is open"))
    `((:console-entry-point . "a web application has a page, not a terminal")
      (:commands-on-path . "a browser installs no commands")
      (:autostart . "only the user can make the browser start an application at login")
      (:service-system-scope . ,service)
      (:service-user-scope . ,service)
      (:service-restart . ,service)
      (:service-restart-delay . ,service)
      (:service-user-account . ,service)
      (:service-environment . ,service)
      (:service-working-directory . ,service)
      (:service-dependencies . ,service)
      (:service-log-file . ,service)
      (:os-requirements . "a browser installs no packages of the operating system")
      (:install-hooks . "nothing of the application runs when it is installed or removed")
      (:signing . "HTTPS says who published a web application, it has no signature")))
  "Why a web application cannot express a feature.")

;; https://html.spec.whatwg.org/multipage/system-state.html#safelisted-scheme
(defparameter *safelisted-schemes*
  '("bitcoin" "ftp" "ftps" "geo" "im" "irc" "ircs" "magnet" "mailto" "matrix" "mms"
    "news" "nntp" "openpgp4fpr" "sftp" "sip" "sms" "smsto" "ssh" "tel" "urn" "webcal"
    "wtai" "xmpp")
  "The URL schemes without web+ that a web application may handle.")

(defun scheme-allowed-p (scheme)
  (or (member scheme *safelisted-schemes* :test #'string=)
      (and (< 4 (length scheme))
           (string= "web+" scheme :end2 4)
           (every (lambda (char) (char<= #\a char #\z)) (subseq scheme 4)))))

(defun media-type-extensions (media-type backend)
  (rest (assoc media-type (pwa-backend-file-extensions backend) :test #'string-equal)))

(defun desktop-entry-list (application reader)
  "What READER returns for APPLICATION's desktop entry, NIL without one."
  (let ((desktop-entry (application-desktop-entry application)))
    (and desktop-entry (funcall reader desktop-entry))))

(defmethod unsupported-features (application (backend pwa-backend))
  (let ((desktop-entry (application-desktop-entry application)))
    (flet ((unsupported (name subject control &rest arguments)
             (make-condition 'unsupported-feature
                             :name name :subject subject :backend backend
                             :reason (apply #'format nil control arguments))))
      (append
       (loop for feature in (call-next-method)
             for name = (unsupported-feature-name feature)
             collect (unsupported name (unsupported-feature-subject feature) "~A"
                                  (or (rest (assoc name *reasons*))
                                      (unsupported-feature-reason feature))))
       (loop for scheme in (desktop-entry-list application #'desktop-entry-url-schemes)
             unless (scheme-allowed-p scheme)
               collect (unsupported :url-schemes desktop-entry
                                    "a web application cannot handle ~A: URLs, only ~
                                     web+name ones and the schemes that HTML lists"
                                    scheme))
       (loop for type in (desktop-entry-list application #'desktop-entry-mime-types)
             unless (media-type-extensions type backend)
               collect (unsupported :file-associations desktop-entry
                                    "the manifest needs the file extensions of ~A ~
                                     (:file-extensions of the backend)"
                                    type))
       (when (and (pwa-backend-threads backend)
                  (not (pwa-backend-host-headers backend)))
         (list (unsupported :threads application
                            "the host has to send the headers of RESPONSE-HEADERS, ~
                             which one that only serves files cannot ~
                             (:host-headers t says that yours does)")))))))
