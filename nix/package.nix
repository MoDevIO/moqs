{
  lib,
  runCommand,
  python3,
  openssl,
  hunspellDicts,
}:

let
  src = lib.fileset.toSource {
    root = ../.;
    fileset = lib.fileset.unions [
      ../shell.qml
      ../greeter.qml
      ../launch.sh
      ../background.jpg
      ../assets
      ../config
      ../modules
      ../scripts
      ../services
    ];
  };

  # Common German words for the vocabulary's sound-alike keywords (nix/german-words.py).
  germanWords =
    runCommand "moqs-german-words"
      {
        nativeBuildInputs = [ (python3.withPackages (p: [ p.wordfreq ])) ];
      }
      ''
        python3 ${./german-words.py} ${hunspellDicts.de_DE}/share/hunspell/de_DE.dic $out
      '';
in
runCommand "moqs" { passthru = { inherit germanWords; }; } ''
  cp -r ${src} $out
  chmod -R u+w $out
  # The helpers in scripts/ run with this python3 (see Games.qml), not whatever is on PATH.
  ln -s ${python3}/bin/python3 $out/scripts/python3
  # Makes LocalSend's certificate (scripts/localsend.py).
  ln -s ${lib.getExe openssl} $out/scripts/openssl
  cp ${germanWords} $out/german-words.txt
''
