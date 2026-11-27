module JoobQUI
  # The colours and typefaces of every mail the product sends: the portal's account and licence mails
  # (`ControlPlane::RecoveryMail`) and the self-hosted server's own (`EmailService`). It is the light ("paper") palette of
  # the console, the portal and the docs (frontend/assets/css/main.css): mail is read on white. ACCENT is the brand's
  # orange at the shade that carries white text and reads on white (4.5:1 or more both ways). Standard library only,
  # so either product can require it alone.
  module MailPalette
    BG      = "#fafafa"
    SURFACE = "#ffffff"
    LINE    = "#e4e4e7"
    INK     = "#171717"
    MUTED   = "#52525b"
    FAINT   = "#5d626c"
    ACCENT  = "#c2410c"
    TINT    = "#f4f4f5"
    MARK    = "#0b0c0e"
    BAR     = "#f4f4f5"
    FONT    = "'Inter',-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,Helvetica,Arial,sans-serif"
    MONO    = "'JetBrains Mono',SFMono-Regular,Menlo,Consolas,monospace"
  end
end
