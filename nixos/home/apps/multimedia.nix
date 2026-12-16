# Media players: mpv configuration and default applications for image, audio
# and video types.
{ lib, pkgs, ... }:

{
  home.packages = with pkgs; [
    imv
    pinta
  ];

  programs.mpv = {
    enable = true;
    config = {
      # auto-safe uses VAAPI for codecs it handles and falls back to software.
      hwdec = "auto-safe";
      save-position-on-quit = true;
      # Size from the video, clamped; Mango leaves mpv's size alone.
      autofit-larger = "78%x83%";
      autofit-smaller = "50%x50%";
    };

    bindings = {
      LEFT = "seek -5 exact";
      RIGHT = "seek 5 exact";
      UP = "seek 5 exact";
      DOWN = "seek -5 exact";
      "Shift+LEFT" = "seek -2 exact";
      "Shift+RIGHT" = "seek 2 exact";
      "Shift+UP" = "seek 2 exact";
      "Shift+DOWN" = "seek -2 exact";
    };
  };

  # imv for images, mpv for the rest; both match their desktop entries.
  xdg.mimeApps = {
    enable = true;
    defaultApplications =
      (lib.genAttrs [
        "image/x-farbfeld"
        "image/tiff"
        "image/tiff-fx"
        "image/png"
        "image/x-png"
        "image/jpeg"
        "image/jpg"
        "image/pjpeg"
        "image/svg+xml"
        "image/gif"
        "image/bmp"
        "image/x-bmp"
        "image/heif"
        "image/avif"
        "image/jxl"
        "image/webp"
        "image/qoi"
      ] (_: [ "imv.desktop" ]))
      // (lib.genAttrs [
        "application/ogg"
        "application/x-ogg"
        "application/mxf"
        "application/sdp"
        "application/smil"
        "application/x-smil"
        "application/streamingmedia"
        "application/x-streamingmedia"
        "application/vnd.rn-realmedia"
        "application/vnd.rn-realmedia-vbr"
        "audio/aac"
        "audio/x-aac"
        "audio/vnd.dolby.heaac.1"
        "audio/vnd.dolby.heaac.2"
        "audio/aiff"
        "audio/x-aiff"
        "audio/m4a"
        "audio/x-m4a"
        "application/x-extension-m4a"
        "audio/mp1"
        "audio/x-mp1"
        "audio/mp2"
        "audio/x-mp2"
        "audio/mp3"
        "audio/x-mp3"
        "audio/mpeg"
        "audio/mpeg2"
        "audio/mpeg3"
        "audio/mpegurl"
        "audio/x-mpegurl"
        "audio/mpg"
        "audio/x-mpg"
        "audio/rn-mpeg"
        "audio/musepack"
        "audio/x-musepack"
        "audio/ogg"
        "audio/scpls"
        "audio/x-scpls"
        "audio/vnd.rn-realaudio"
        "audio/wav"
        "audio/x-pn-wav"
        "audio/x-pn-windows-pcm"
        "audio/x-realaudio"
        "audio/x-pn-realaudio"
        "audio/x-ms-wma"
        "audio/x-pls"
        "audio/x-wav"
        "video/mpeg"
        "video/x-mpeg2"
        "video/x-mpeg3"
        "video/mp4v-es"
        "video/x-m4v"
        "video/mp4"
        "application/x-extension-mp4"
        "video/divx"
        "video/vnd.divx"
        "video/msvideo"
        "video/x-msvideo"
        "video/ogg"
        "video/quicktime"
        "video/vnd.rn-realvideo"
        "video/x-ms-afs"
        "video/x-ms-asf"
        "audio/x-ms-asf"
        "application/vnd.ms-asf"
        "video/x-ms-wmv"
        "video/x-ms-wmx"
        "video/x-ms-wvxvideo"
        "video/x-avi"
        "video/avi"
        "video/x-flic"
        "video/fli"
        "video/x-flc"
        "video/flv"
        "video/x-flv"
        "video/x-theora"
        "video/x-theora+ogg"
        "video/x-matroska"
        "video/mkv"
        "audio/x-matroska"
        "application/x-matroska"
        "video/webm"
        "audio/webm"
        "audio/vorbis"
        "audio/x-vorbis"
        "audio/x-vorbis+ogg"
        "video/x-ogm"
        "video/x-ogm+ogg"
        "application/x-ogm"
        "application/x-ogm-audio"
        "application/x-ogm-video"
        "application/x-shorten"
        "audio/x-shorten"
        "audio/x-ape"
        "audio/x-wavpack"
        "audio/x-tta"
        "audio/AMR"
        "audio/ac3"
        "audio/eac3"
        "audio/amr-wb"
        "video/mp2t"
        "audio/flac"
        "audio/mp4"
        "application/x-mpegurl"
        "video/vnd.mpegurl"
        "application/vnd.apple.mpegurl"
        "audio/x-pn-au"
        "video/3gp"
        "video/3gpp"
        "video/3gpp2"
        "audio/3gpp"
        "audio/3gpp2"
        "video/dv"
        "audio/dv"
        "audio/opus"
        "audio/vnd.dts"
        "audio/vnd.dts.hd"
        "audio/x-adpcm"
        "application/x-cue"
        "audio/m3u"
        "audio/vnd.wave"
        "video/vnd.avi"
      ] (_: [ "mpv.desktop" ]));
  };
}
