{
  flake.modules.homeManager.desktopMimeApps = {
    xdg.mimeApps = {
      enable = true;

      defaultApplications = {
        "text/html" = "google-chrome.desktop";
        "x-scheme-handler/http" = "google-chrome.desktop";
        "x-scheme-handler/https" = "google-chrome.desktop";
        "x-scheme-handler/clash" = "flclash-url-handler.desktop";
        "x-scheme-handler/clashmeta" = "flclash-url-handler.desktop";
        "x-scheme-handler/flclash" = "flclash-url-handler.desktop";
        "x-scheme-handler/t3code" = "com.t3tools.T3Code.desktop";
        "x-scheme-handler/zcode" = "zcode.desktop";
        "x-scheme-handler/codex" = "chatgpt.desktop";
      };
      associations.added = {
        "text/html" = "google-chrome.desktop";
        "x-scheme-handler/codex" = "chatgpt.desktop";
        "x-scheme-handler/http" = "google-chrome.desktop";
        "x-scheme-handler/https" = "google-chrome.desktop";
        "x-scheme-handler/zcode" = "zcode.desktop";
      };
    };
    # KDE rewrites this file at login, turning the link into a regular file that fails the
    # next activation; the declared associations take it back instead.
    xdg.configFile."mimeapps.list".force = true;
  };
}
