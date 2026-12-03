# Ferestre 0.1.30

This launcher update continues to use runtime 11.0.20261124.1.

- **Upload saves to the cloud**, in a game's menu, sends the game's saves back to your Xbox account (`ferestre cloud-saves TITLE --upload`). It first checks what would be sent and asks before uploading. Only saves that changed on this computer since the last restore or upload are sent. Nothing in the cloud is deleted. A save that changed both here and in the cloud stays as it is unless you choose **Replace Cloud Copies**, and every cloud copy that is replaced is downloaded to a backup folder first. The upload is refused while the game runs. See `docs/SAVES.md`.
- The bundled Xbox client says when it can upload saves, and where it kept the cloud copies it replaced.
- Runtime downloads and update checks still use the original repository until it moves to github.com/amr0th.
