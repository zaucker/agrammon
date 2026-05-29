use v6;
use POFile;
use YAMLish;

class Agrammon::Config {
    has %.general;
    has %.database;
    has %.gui;
    has %.model;
    has @.versions;
    has %.translations;
    has $!base-url;

    method load(Str $path) {
        my $yaml = slurp($path);
        my $config = load-yaml($yaml);

        %!general      = $config<General>;
        %!database     = $config<Database>;
        %!gui          = $config<GUI>;
        %!model        = $config<Model>;
        # New schema: Model.versions (a plain version-string list). Legacy
        # schema: a top-level Versions block (rich entries with version/
        # guiVersion/url/title). Kept raw here; `version-ids` normalizes both
        # to a list of version strings.
        @!versions     = (%!model<versions> // $config<Versions> // ()).list;
        %!translations = self!get-translations;
        $!base-url     = $config<GUI><baseUrl>;
    }

    method model-path {
        %!model<path>
    }

    method gui-url {
        $!base-url;
    }

    method gui-variant {
        %!gui<variant>;
    }

    # The GUI title hash ({de,en,fr,...}). Any `%VERSION%` placeholder is
    # replaced with $version (defaults to the deployment's default version).
    # Legacy titles with the version baked in contain no placeholder, so the
    # substitution is a no-op for them.
    method gui-title($version = self.model-version) {
        my %title = %!gui<title> // return %!gui<title>;
        my $v = $version // '';
        return %( %title.map({ .key => .value.subst('%VERSION%', $v, :g) }) );
    }

    # User-visible short version label (e.g. '7.0'). Optional legacy override;
    # falls through to the deployment default version when not set.
    method gui-version {
        %!gui<version> // self.model-version;
    }

    method model-variant {
        %!model<variant>;
    }

    method model-top {
        %!model<top>;
    }

    # The deployment's default (and DB-tagging) version. Explicit Model.version
    # wins (legacy schema); otherwise it's the newest of Model.versions.
    method model-version {
        %!model<version> // self.newest-version;
    }

    # Configured switchable versions normalized to plain version strings,
    # accepting both the new (string) and legacy (rich hash) entry shapes.
    method version-ids {
        @!versions.map({ $_ ~~ Associative ?? .<version> !! $_ }).grep(*.defined).Array;
    }

    # Newest configured version (by semantic-version ordering), or Nil if none.
    method newest-version {
        self.version-ids.sort({ Version.new(~$^a) <=> Version.new(~$^b) }).tail;
    }

    # Other Model.version strings this deployment accepts as data-
    # compatible: datasets tagged with any of these will be claimed
    # (promoted to Model.version) on first open. Empty list = strict
    # mode (only the deployment's own dataset rows are openable).
    method model-compatible-versions {
        (%!model<compatibleVersions> // ()).list;
    }

    method agrammon-variant {
        # `version` tags rows written to `dataset.dataset_version`. Sourced
        # from Model.version (the same identifier the frontend compares
        # against in the version switcher), so that dataset table rows
        # written by this deployment are recognized as belonging to it.
        # Was Database.version historically — see CHANGELOG.
        %(
            version             => self.model-version,
            gui                 => %!gui<variant>,
            model               => %!model<variant>,
            compatible-versions => self.model-compatible-versions,
        );
    }

    method db-conninfo {
        return 'dbname='   ~ %!database<name> ~ ' '
             ~ 'host='     ~ %!database<host> ~ ' '
             ~ 'port='     ~ (%!database<port> // '5432') ~ ' '
             ~ 'user='     ~ %!database<user> ~ ' '
             ~ 'password=' ~ %!database<password>;
    }

    method submission {
        %!gui<submission>
    }

    method !get-translations {
        my @files = %!general<translationDir>.IO.dir.grep(*.extension eq 'po');
        my %lx;
        for @files -> $file {
            $file ~~ / $<locale> = [.+]\.po $/;
            my $locale = $file.basename.subst(/'.po'$/, '');
            my $lang = $locale.subst(/_.+/, '');
            my $po = POFile.load($file);
            for @$po -> POFile::Entry $entry {
                with $entry.msgid -> $id {
                    %lx{$lang}{$id} = $entry.msgstr;
                }
            }
        }
        return %lx;
    }

}
