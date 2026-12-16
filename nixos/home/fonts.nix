# Font fallbacks and rendering tuning (FreeType stem-darkening, icon-font
# rules), adapted from lucidglyph. Primary families come from Stylix.
{ pkgs, ... }:

{
  home.packages = with pkgs; [
    noto-fonts-cjk-sans
    noto-fonts-cjk-serif
    noto-fonts-monochrome-emoji
    dejavu_fonts
    corefonts
  ];

  fonts.fontconfig = {
    enable = true;

    antialiasing = true;
    hinting = "slight";
    subpixelRendering = "none";

    configFile = {
      # Embolden tiny glyphs to compensate for missing stem-darkening.
      lucidglyph-embolden = {
        priority = 20;
        text = ''
          <?xml version="1.0"?>
          <!DOCTYPE fontconfig SYSTEM "urn:fontconfig:fonts.dtd">
          <fontconfig>
            <description>Stem-darkening fallback through emboldening that compensates the lack of stem-darkening on very small glyph sizes</description>

            <match target="font">
              <test name="pixelsize" compare="less">
                <double>14.0</double>
              </test>

              <edit name="embolden" mode="assign">
                <bool>true</bool>
              </edit>
            </match>
          </fontconfig>
        '';
      };

      # Disable hinting for icon fonts so stem-darkening is skipped.
      lucidglyph-icon-fonts = {
        priority = 70;
        text = ''
          <?xml version="1.0"?>
          <!DOCTYPE fontconfig SYSTEM "urn:fontconfig:fonts.dtd">
          <fontconfig>
            <description>Detect icon fonts and disable hinting/emboldening for them</description>

            <match target="font">
              <!-- Font lacks ASCII (&) -->
              <test name="charset" compare="not_contains">
                <charset><int>0x0026</int></charset>
              </test>
              <!-- Font lacks Cyrillic (А) -->
              <test name="charset" compare="not_contains">
                <charset><int>0x0410</int></charset>
              </test>
              <!-- Font lacks Greek (α) -->
              <test name="charset" compare="not_contains">
                <charset><int>0x03B1</int></charset>
              </test>
              <!-- Font lacks Arabic (ع) -->
              <test name="charset" compare="not_contains">
                <charset><int>0x0639</int></charset>
              </test>
              <!-- Font lacks CJK Unified Ideographs (中) -->
              <test name="charset" compare="not_contains">
                <charset><int>0x4E2D</int></charset>
              </test>
              <!-- Font lacks Hebrew (א) -->
              <test name="charset" compare="not_contains">
                <charset><int>0x05D0</int></charset>
              </test>
              <!-- Font lacks Devanagari (अ) -->
              <test name="charset" compare="not_contains">
                <charset><int>0x0905</int></charset>
              </test>
              <!-- Font lacks Thai (ก) -->
              <test name="charset" compare="not_contains">
                <charset><int>0x0E01</int></charset>
              </test>
              <!-- Font lacks Georgian (ა) -->
              <test name="charset" compare="not_contains">
                <charset><int>0x10D0</int></charset>
              </test>
              <!-- Font lacks Armenian (Ա) -->
              <test name="charset" compare="not_contains">
                <charset><int>0x0531</int></charset>
              </test>
              <!-- Font lacks Ethiopic (አ) -->
              <test name="charset" compare="not_contains">
                <charset><int>0x12A0</int></charset>
              </test>
              <!-- Font lacks Tamil (அ) -->
              <test name="charset" compare="not_contains">
                <charset><int>0x0B85</int></charset>
              </test>
              <!-- Font lacks Bengali (অ) -->
              <test name="charset" compare="not_contains">
                <charset><int>0x0985</int></charset>
              </test>

              <edit name="hinting" mode="assign">
                <bool>false</bool>
              </edit>
              <edit name="embolden" mode="assign">
                <bool>false</bool>
              </edit>
            </match>

            <match target="font">
              <!-- Font lacks ASCII (Space) -->
              <test name="charset" compare="not_contains">
                <charset><int>0x0020</int></charset>
              </test>
              <!-- Font lacks Cyrillic (А) -->
              <test name="charset" compare="not_contains">
                <charset><int>0x0410</int></charset>
              </test>
              <!-- Font lacks Greek (α) -->
              <test name="charset" compare="not_contains">
                <charset><int>0x03B1</int></charset>
              </test>
              <!-- Font lacks Arabic (ع) -->
              <test name="charset" compare="not_contains">
                <charset><int>0x0639</int></charset>
              </test>
              <!-- Font lacks CJK Unified Ideographs (中) -->
              <test name="charset" compare="not_contains">
                <charset><int>0x4E2D</int></charset>
              </test>
              <!-- Font lacks Hebrew (א) -->
              <test name="charset" compare="not_contains">
                <charset><int>0x05D0</int></charset>
              </test>
              <!-- Font lacks Devanagari (अ) -->
              <test name="charset" compare="not_contains">
                <charset><int>0x0905</int></charset>
              </test>
              <!-- Font lacks Thai (ก) -->
              <test name="charset" compare="not_contains">
                <charset><int>0x0E01</int></charset>
              </test>
              <!-- Font lacks Georgian (ა) -->
              <test name="charset" compare="not_contains">
                <charset><int>0x10D0</int></charset>
              </test>
              <!-- Font lacks Armenian (Ա) -->
              <test name="charset" compare="not_contains">
                <charset><int>0x0531</int></charset>
              </test>
              <!-- Font lacks Ethiopic (አ) -->
              <test name="charset" compare="not_contains">
                <charset><int>0x12A0</int></charset>
              </test>
              <!-- Font lacks Tamil (அ) -->
              <test name="charset" compare="not_contains">
                <charset><int>0x0B85</int></charset>
              </test>
              <!-- Font lacks Bengali (অ) -->
              <test name="charset" compare="not_contains">
                <charset><int>0x0985</int></charset>
              </test>

              <edit name="hinting" mode="assign">
                <bool>false</bool>
              </edit>
              <edit name="embolden" mode="assign">
                <bool>false</bool>
              </edit>
            </match>

            <match target="font">
              <test name="family" qual="any" compare="contains">
                <string>Font Awesome</string>
              </test>
              <edit name="hinting" mode="assign">
                <bool>false</bool>
              </edit>
              <edit name="embolden" mode="assign">
                <bool>false</bool>
              </edit>
            </match>

            <match target="font">
              <test name="family" qual="any" compare="eq">
                <string>codicon</string>
              </test>
              <edit name="hinting" mode="assign">
                <bool>false</bool>
              </edit>
              <edit name="embolden" mode="assign">
                <bool>false</bool>
              </edit>
            </match>

            <match target="font">
              <test name="family" qual="any" compare="eq">
                <string>Symbols Nerd Font</string>
              </test>
              <edit name="hinting" mode="assign">
                <bool>false</bool>
              </edit>
              <edit name="embolden" mode="assign">
                <bool>false</bool>
              </edit>
            </match>

            <match target="font">
              <test name="family" qual="any" compare="eq">
                <string>Material Symbols</string>
              </test>
              <edit name="hinting" mode="assign">
                <bool>false</bool>
              </edit>
              <edit name="embolden" mode="assign">
                <bool>false</bool>
              </edit>
            </match>

            <match target="font">
              <test name="family" qual="any" compare="eq">
                <string>Google Symbols</string>
              </test>
              <edit name="hinting" mode="assign">
                <bool>false</bool>
              </edit>
              <edit name="embolden" mode="assign">
                <bool>false</bool>
              </edit>
            </match>
          </fontconfig>
        '';
      };
    };
  };

  # Stem-darkening improves small-text legibility at ~147 PPI.
  home.sessionVariables.FREETYPE_PROPERTIES = "autofitter:no-stem-darkening=0 autofitter:darkening-parameters=500,400,1000,400,2500,400,4000,0 cff:no-stem-darkening=0 type1:no-stem-darkening=0 t1cid:no-stem-darkening=0";

  # Stop Qt from rendering synthesized bold too heavy; also set for Flatpaks.
  home.sessionVariables.QT_NO_SYNTHESIZED_BOLD = "1";
}
