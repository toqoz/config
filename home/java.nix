{ pkgs, ... }:
{
  # Latest LTS JDK for running Gradle/AGP and Android CLI tools. Projects
  # still pick their bytecode target (e.g. JVM 17) in their own build files.
  # programs.java also exports JAVA_HOME.
  programs.java = {
    enable = true;
    package = pkgs.jdk25;
  };
}
