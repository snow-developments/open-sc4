/// Finds the folder holding SimCity 4's data files.
///
/// Authors: Chance Snow
/// Copyright: Copyright © 2026 Chance Snow. All rights reserved.
/// License: AGPLv3 License
module sc4.game;

import std.file : dirEntries, exists, isDir, mkdirRecurse, readText, SpanMode, write;
import std.json : JSONOptions, JSONType, JSONValue, parseJSON;
import std.path : absolutePath, baseName, buildNormalizedPath, buildPath, dirName, expandTilde;
import std.process : environment;

/// Environment variable naming the game folder.
enum gameFolderVariable = "OPEN_SC4_GAME_DIR";

/// Steam's ID for SimCity 4 Deluxe.
private enum steamAppId = "24780";
private enum settingsKey = "gameFolder";

/// Whether `path` is a folder holding SimCity 4's data files.
bool isGameFolder(string path) {
  import std.algorithm : any;
  import std.uni : toLower;

  try return path.length > 0 && path.exists && path.isDir
    && path.dirEntries(SpanMode.shallow).any!(entry => entry.name.baseName.toLower == "simcity_1.dat");
  catch (Exception) return false;
}

/// Every value of `key` in the text of a Steam VDF or ACF file.
string[] vdfValues(string text, string key) {
  import std.algorithm : map;
  import std.array : array, replace;
  import std.regex : escaper, matchAll, regex;
  import std.conv : text_ = text;

  auto pattern = regex(`"` ~ key.escaper.text_ ~ `"\s+"((?:\\.|[^"\\])*)"`);
  return text.matchAll(pattern).map!(match => match[1].replace(`\\`, `\`).replace(`\"`, `"`)).array;
}

/// The folder of this program's settings. Returns: `null` if the OS names no home for it.
private string configFolder() {
  version (Windows) {
    const appData = environment.get("APPDATA");
    return appData.length ? buildPath(appData, "OpenSC4") : null;
  } else {
    auto base = environment.get("XDG_CONFIG_HOME");
    if (!base.length && environment.get("HOME").length) base = buildPath(environment.get("HOME"), ".config");
    return base.length ? buildPath(base, "open-sc4") : null;
  }
}

/// Folders Steam may be installed in.
private string[] systemSteamRoots() {
  version (Windows) {
    import std.windows.registry : Registry, RegistryException;

    string[] roots;
    try roots ~= Registry.currentUser.getKey(`Software\Valve\Steam`).getValue("SteamPath").value_SZ;
    catch (RegistryException) {}
    const programFiles = environment.get("ProgramFiles(x86)");
    if (programFiles.length) roots ~= buildPath(programFiles, "Steam");
    return roots;
  } else {
    const home = environment.get("HOME");
    if (!home.length) return null;
    return [
      buildPath(home, ".local/share/Steam"),
      buildPath(home, ".steam/steam"),
      buildPath(home, ".var/app/com.valvesoftware.Steam/.local/share/Steam"),
    ];
  }
}

private string pickFolderWindow() {
  import nfde : getError, pickFolder, Result;

  string path;
  const result = pickFolder(path);
  if (result == Result.error) throw new Exception(getError());
  return result == Result.okay ? path : null;
}

private string readFolderFromTerminal() {
  import std.stdio : stdin, stdout;

  stdout.write("Type the path of your SimCity 4 folder (leave empty to quit): ");
  stdout.flush();
  return stdin.readln();
}

/// Where to look for the game folder, in order.
struct GameSearch {
  /// Value of the `gameFolderVariable` environment variable.
  string environmentFolder;
  /// Path of the settings file.
  string settingsFile;
  /// Steam installation folders.
  string[] steamRoots;
  /// Ask for a folder in a window. Returns: `null` if the dialog was cancelled.
  string delegate() pickFolder;
  /// Ask for a folder in the terminal. Returns: `null` when there is nothing more to read.
  string delegate() readFolder;
  /// Report a source that was skipped.
  void delegate(string) warn;

  /// The places to look on this computer.
  static GameSearch system() {
    import std.functional : toDelegate;
    import std.stdio : stderr;

    GameSearch search;
    search.environmentFolder = environment.get(gameFolderVariable);
    const folder = configFolder();
    if (folder.length) search.settingsFile = buildPath(folder, "settings.json");
    search.steamRoots = systemSteamRoots();
    search.pickFolder = toDelegate(&pickFolderWindow);
    search.readFolder = toDelegate(&readFolderFromTerminal);
    search.warn = (string message) { stderr.writeln("warning: ", message); };
    return search;
  }

  /// Returns: The first game folder found, or `null`. A folder chosen by the user is saved.
  string find() {
    if (environmentFolder.length) {
      if (isGameFolder(environmentFolder)) return environmentFolder;
      report(gameFolderVariable ~ " is not a SimCity 4 folder: " ~ environmentFolder);
    }
    if (auto saved = savedFolder()) return saved;
    foreach (folder; steamFolders()) if (isGameFolder(folder)) return folder;
    if (auto picked = askInWindow()) return picked;
    return askInTerminal();
  }

  private void report(string message) {
    if (warn !is null) warn(message);
  }

  private JSONValue readSettings() {
    auto settings = settingsFile.readText.parseJSON;
    if (settings.type != JSONType.object) throw new Exception("Expected a JSON object");
    return settings;
  }

  private string savedFolder() {
    if (!settingsFile.length || !settingsFile.exists) return null;
    try {
      auto settings = readSettings();
      if (settingsKey !in settings) return null;
      const folder = settings[settingsKey].str;
      if (isGameFolder(folder)) return folder;
      report("The saved folder is not a SimCity 4 folder: " ~ folder);
    } catch (Exception error) report("Could not read " ~ settingsFile ~ ": " ~ error.msg);
    return null;
  }

  private void save(string folder) {
    if (!settingsFile.length) return;
    try {
      // A settings file that cannot be read is left alone rather than overwritten.
      auto settings = settingsFile.exists ? readSettings() : parseJSON("{}");
      settings[settingsKey] = folder;
      mkdirRecurse(settingsFile.dirName);
      write(settingsFile, settings.toPrettyString(JSONOptions.doNotEscapeSlashes));
    } catch (Exception error) report("Could not save " ~ settingsFile ~ ": " ~ error.msg);
  }

  private string[] steamFolders() {
    string[] folders;
    foreach (root; steamRoots) {
      auto libraries = [root];
      try {
        const list = buildPath(root, "steamapps", "libraryfolders.vdf");
        if (list.exists) libraries ~= vdfValues(list.readText, "path");
      } catch (Exception error) report("Could not list the Steam libraries in " ~ root ~ ": " ~ error.msg);

      foreach (library; libraries) {
        try {
          const manifest = buildPath(library, "steamapps", "appmanifest_" ~ steamAppId ~ ".acf");
          if (!manifest.exists) continue;
          foreach (name; vdfValues(manifest.readText, "installdir"))
            folders ~= buildPath(library, "steamapps", "common", name);
        } catch (Exception error) report("Could not read the Steam library " ~ library ~ ": " ~ error.msg);
      }
    }
    return folders;
  }

  private string askInWindow() {
    if (pickFolder is null) return null;
    try {
      auto picked = pickFolder();
      if (!picked.length) return null;
      if (isGameFolder(picked)) return keep(picked);
      report("Not a SimCity 4 folder: " ~ picked);
    } catch (Exception error) report("Could not open the folder picker: " ~ error.msg);
    return null;
  }

  private string askInTerminal() {
    import std.string : strip;

    while (readFolder !is null) {
      auto answer = readFolder().strip;
      // Dragging a folder onto a terminal often quotes its path.
      if (answer.length >= 2 && answer[0] == answer[$ - 1] && (answer[0] == '"' || answer[0] == '\''))
        answer = answer[1 .. $ - 1];
      if (!answer.length) break;
      answer = answer.expandTilde;
      if (isGameFolder(answer)) return keep(answer);
      report("Not a SimCity 4 folder: " ~ answer);
    }
    return null;
  }

  private string keep(string folder) {
    folder = folder.absolutePath.buildNormalizedPath;
    save(folder);
    return folder;
  }
}

version (unittest) {
  import sc4.testing;

  private string makeGameFolder(string parent, string name) {
    writeFile(buildPath(parent, name, "SimCity_1.dat"));
    return buildPath(parent, name);
  }
}

unittest {
  auto root = makeTempFolder();
  scope (exit) removeFolder(root);

  assert(isGameFolder(makeGameFolder(root, "game")));
  writeFile(buildPath(root, "shouting", "SIMCITY_1.DAT"));
  assert(isGameFolder(buildPath(root, "shouting")));

  writeFile(buildPath(root, "other", "readme.txt"));
  assert(!isGameFolder(buildPath(root, "other")));
  assert(!isGameFolder(buildPath(root, "missing")));
  assert(!isGameFolder(buildPath(root, "other", "readme.txt")));
  assert(!isGameFolder(null));
}

unittest {
  const text = "\"libraryfolders\"\n{\n\t\"0\"\n\t{\n\t\t\"path\"\t\t\"C:\\\\Program Files (x86)\\\\Steam\"\n\t}\n"
    ~ "\t\"1\"\n\t{\n\t\t\"path\"\t\t\"/mnt/games\"\n\t}\n}\n";
  assert(vdfValues(text, "path") == [`C:\Program Files (x86)\Steam`, "/mnt/games"]);
  assert(vdfValues(text, "installdir") == []);
}

// The environment variable wins over the settings file, and an unusable one is skipped.
unittest {
  import std.json : JSONValue;

  auto root = makeTempFolder();
  scope (exit) removeFolder(root);
  const fromVariable = makeGameFolder(root, "variable");
  const fromSettings = makeGameFolder(root, "settings");

  GameSearch search;
  search.settingsFile = buildPath(root, "config", "settings.json");
  writeFile(search.settingsFile, JSONValue(["gameFolder": fromSettings]).toString);

  search.environmentFolder = fromVariable;
  assert(search.find() == fromVariable);

  string[] warnings;
  search.warn = (string message) { warnings ~= message; };
  search.environmentFolder = buildPath(root, "missing");
  assert(search.find() == fromSettings);
  assert(warnings.length == 1);
}

// A broken settings file is skipped with a warning.
unittest {
  auto root = makeTempFolder();
  scope (exit) removeFolder(root);

  GameSearch search;
  search.settingsFile = writeFile(buildPath(root, "settings.json"), "not json");
  string[] warnings;
  search.warn = (string message) { warnings ~= message; };

  assert(search.find() is null);
  assert(warnings.length == 1);
}

// A Steam install is found in any Steam library.
unittest {
  auto root = makeTempFolder();
  scope (exit) removeFolder(root);
  const steam = buildPath(root, "steam");
  const library = buildPath(root, "library");
  writeFile(buildPath(steam, "steamapps", "libraryfolders.vdf"), "\"path\"\t\t\"" ~ library ~ "\"\n");
  writeFile(buildPath(library, "steamapps", "appmanifest_24780.acf"), "\"installdir\"\t\t\"SimCity 4 Deluxe\"\n");
  const game = makeGameFolder(buildPath(library, "steamapps", "common"), "SimCity 4 Deluxe");

  GameSearch search;
  search.steamRoots = [buildPath(root, "no-steam-here"), steam];
  search.settingsFile = buildPath(root, "settings.json");
  assert(search.find() == game);

  import std.file : exists;
  assert(!search.settingsFile.exists, "Only a folder the user chose is saved");
}

// A folder picked in the window is saved and found again without asking.
unittest {
  import std.file : readText;
  import std.json : parseJSON;

  auto root = makeTempFolder();
  scope (exit) removeFolder(root);
  const game = makeGameFolder(root, "game");

  GameSearch search;
  search.settingsFile = writeFile(buildPath(root, "config", "settings.json"), `{"other": 1}`);
  search.pickFolder = () => game;
  search.readFolder = delegate string() { assert(0, "The terminal comes after the window"); };
  assert(search.find() == game);

  const settings = search.settingsFile.readText.parseJSON;
  assert(settings["gameFolder"].str == game);
  assert(settings["other"].integer == 1, "Other settings are kept");

  search.pickFolder = delegate string() { assert(0, "The saved folder should be used"); };
  assert(search.find() == game);
}

// After a cancelled or failed dialog the terminal is asked, until the answer works.
unittest {
  import std.file : exists;

  auto root = makeTempFolder();
  scope (exit) removeFolder(root);
  const game = makeGameFolder(root, "game");

  string[] answers = [buildPath(root, "missing"), "  '" ~ game ~ "'  \n"];
  GameSearch search;
  search.settingsFile = buildPath(root, "new", "settings.json");
  search.pickFolder = () => cast(string) null;
  search.readFolder = () {
    if (answers.length == 0) return null;
    auto answer = answers[0];
    answers = answers[1 .. $];
    return answer;
  };
  assert(search.find() == game);
  assert(search.settingsFile.exists);

  search.settingsFile = buildPath(root, "unused.json");
  search.pickFolder = delegate string() { throw new Exception("No display"); };
  answers = ["\n", game];
  assert(search.find() is null, "An empty answer gives up");
  assert(!search.settingsFile.exists);
}
