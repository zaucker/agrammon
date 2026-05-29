use v6;

use IO::Path::ChildSecure;

use Agrammon::Config;
use Agrammon::DataSource::DB;
use Agrammon::DataSource::CSV;
use Agrammon::DataSource::JSON;
use Agrammon::DB::Dataset;
use Agrammon::DB::Datasets;
use Agrammon::DB::User;
use Agrammon::DB::Tags;
use Agrammon::Documentation;
use Agrammon::Email;
use Agrammon::Model;
use Agrammon::ModelCache;
use Agrammon::ModelRegistry;
use Agrammon::OutputsCache;
use Agrammon::OutputFormatter::Compare;
use Agrammon::OutputFormatter::CSV;
use Agrammon::OutputFormatter::ExcelFast;
use Agrammon::OutputFormatter::JSON;
use Agrammon::OutputFormatter::PDF;
use Agrammon::OutputFormatter::Text;
use Agrammon::Performance;
use Agrammon::TechnicalParser;
use Agrammon::Timestamp;
use Agrammon::UI::Web;
use Agrammon::Validation;
use Agrammon::Web::SessionUser;

class Agrammon::Web::Service {
    has Agrammon::Config $.cfg;
    has Agrammon::Model  $.model;
    has %.technical-parameters;
    has Agrammon::UI::Web $.ui-web .= new(:$!model);
    has Agrammon::OutputsCache $!outputs-cache .= new;
    has Agrammon::ModelRegistry $!model-registry;

    #| Lazily-built registry that resolves model versions (other than the
    #| deployment default) in-process. Used by the cross-version compare path.
    method !model-registry(--> Agrammon::ModelRegistry) {
        $!model-registry //= Agrammon::ModelRegistry.new(
            default-model   => $!model,
            default-version => $!cfg.model-version,
            versions-root   => $!model.path.IO.parent,
            model-top       => $!cfg.model-top,
        );
    }

    #| Technical parameters for a given version. The deployment default reuses
    #| the parameters loaded at startup unless an explicit file is requested.
    #| technical.cfg is an optional override; a version without one runs on the
    #| model's baked-in technical defaults, so a missing file is not an error.
    method !technical-for(Str $version, $technical-file) {
        my $is-default = !$version.defined || $version eq '' || $version eq $!cfg.model-version;
        return %!technical-parameters if $is-default && !$technical-file;
        my $dir  = $is-default ?? $!model.path !! $!model.path.IO.parent.add($version);
        my $file = $technical-file || 'technical.cfg';
        return $dir.IO.add($file).e ?? load-technical($dir, $file) !! %();
    }

    #| The version the user is currently working in: their selected version,
    #| or the deployment default (newest) when none is chosen. This single
    #| "active version" drives dataset reads/writes, the input form, output
    #| computation, and the promote-on-write target.
    method !active-version(Agrammon::Web::SessionUser $user --> Str) {
        $user.working-version // $!cfg.model-version
    }

    #| agrammon-variant for this user's active version. Identical to the
    #| deployment default when no version is selected. The compatible set is
    #| the configured switchable + legacy versions that are strictly older
    #| than the active version (relaxed reads + promote-on-write are upward
    #| only).
    method !variant-for(Agrammon::Web::SessionUser $user) {
        my $active = self!active-version($user);
        my %variant = $!cfg.agrammon-variant;
        %variant<version>             = $active;
        %variant<compatible-versions> = self!compatible-for($active);
        return %variant;
    }

    #| Versions whose datasets this instance accepts while $active is the
    #| working version: the loadable versions plus extra legacy tags
    #| (compatibleVersions), restricted to those strictly older than $active.
    method !compatible-for(Str $active --> List) {
        my $a = Version.new(~$active);
        return ($!cfg.version-ids.Slip, $!cfg.model-compatible-versions.Slip)
            .flat.unique
            .grep({ Version.new(~$_) < $a })
            .list;
    }

    method !model-for(Agrammon::Web::SessionUser $user --> Agrammon::Model) {
        self!model-registry.model-for(self!active-version($user));
    }

    method !ui-web-for(Agrammon::Web::SessionUser $user --> Agrammon::UI::Web) {
        self!model-registry.ui-web-for(self!active-version($user));
    }

    #| return config hash as expected by Web GUI. When a session user is given,
    #| `version` reflects their active (selected) version so the GUI version
    #| selector can highlight it; without a user it is the deployment default.
    method get-cfg(Agrammon::Web::SessionUser $user?) {
        my %gui   = $!cfg.gui;
        my %model = $!cfg.model;
        my $version = $user.defined ?? self!active-version($user) !! $!cfg.model-version;
        my %cfg = (
            guiVariant   => %gui<variant>,
            modelVariant => %model<variant>,
            title        => $!cfg.gui-title($version),
            variant      => %model<variant>,
            version      => $version,
            guiVersion   => $!cfg.gui-version,
            submission   => %gui<submission>,
            baseUrl      => %gui<baseUrl>,
            versions     => $!cfg.version-ids,
        );
        return %cfg;
    }

    #| Set the user's active (selected) version for in-instance version
    #| switching. Validated against the configured versions; persisted in the
    #| session. Returns the active version actually in effect.
    method set-version(Agrammon::Web::SessionUser $user, Str $version --> Str) {
        my @available = ($!cfg.model-version, |$!cfg.version-ids).grep(*.defined);
        die "Unknown model version '$version'" unless $version (elem) @available;
        $user.set-working-version($version);
        return self!active-version($user);
    }

    #| return list of datasets as expected by Web GUI
    method get-datasets(Agrammon::Web::SessionUser $user) {
        return Agrammon::DB::Datasets.new(
            :$user, :agrammon-variant(self!variant-for($user))
        ).load.list;
    }

    method delete-datasets(Agrammon::Web::SessionUser $user, @datasets) {
        return Agrammon::DB::Datasets.new(:$user, :agrammon-variant(self!variant-for($user))).delete(@datasets);
    }

    #| return list of datasets as expected by Web GUI
    method send-datasets(Agrammon::Web::SessionUser $user, @datasets, $recipient, $language) {
        # prevent SPAMing
        die X::Agrammon::DB::User::UnknownUser.new(:username($recipient)) unless Agrammon::DB::User.new(:username($recipient)).exists;

        my %lx      = $!cfg.translations{$language};
        my $sent    = Agrammon::DB::Datasets.new(
            :$user, :agrammon-variant(self!variant-for($user))
        ).send(@datasets, $recipient)<sent>;

        # set in t/webservice.t to avoid sending email
        if not %*ENV<AGRAMMON_TESTING> {
            my $sender  = $user.username;
            my $subject = $sent == 1 ?? %lx{'new dataset'}[0]  !! %lx{'new dataset'}[1];
            my $format  = $sent == 1 ?? %lx{'dataset sent'}[0] !! %lx{'dataset sent'}[1];
            my $msg     = sprintf $format, @datasets.join(', '), $sender;
            Agrammon::Email.new(
                :to($recipient),
                :from('support@agrammon.ch'),
                :$subject,
                :$msg,
            ).send;
        }
        return %(:$sent);
    }

    method load-dataset(Agrammon::Web::SessionUser $user, Str $name) {
        my @data = Agrammon::DB::Dataset.new(
            :$user,
            :agrammon-variant(self!variant-for($user)),
            :$name
        ).load.data;
        return @data;
    }

    method create-dataset(Agrammon::Web::SessionUser $user, Str $name) {
        return Agrammon::DB::Dataset.new(
            :$user,
            :agrammon-variant(self!variant-for($user)),
            :$name
        ).create.name;
    }

    method clone-dataset(Agrammon::Web::SessionUser $user,
                         $current-username, Str $new-username,
                         Str $old-dataset, Str $new-dataset --> Nil) {
        Agrammon::DB::Dataset.new(
            :$user,
            :agrammon-variant(self!variant-for($user))
        ).clone(:$current-username, :$new-username, :$old-dataset, :$new-dataset);
    }

    method rename-dataset(Agrammon::Web::SessionUser $user, Str $old, Str $new --> Nil) {
        Agrammon::DB::Dataset.new(
            :$user,
            :agrammon-variant(self!variant-for($user)),
            :name($old)
        ).rename($new);
    }

    method submit-dataset(Agrammon::Web::SessionUser $user, %params) {
        my %lx = $!cfg.translations{%params<language> // 'de'};

        my $recipientKey = %params<recipientKey>;
        my $recipientMail;
        for @($!cfg.submission) -> %s {
            $recipientMail = %s<email> if %s<key> eq $recipientKey;
        }
        die "Recipient for key $recipientKey not found" unless $recipientMail;

        my $old-dataset  = %params<oldDataset>;
        my $new-dataset  = submission-dataset(%params);
        self.clone-dataset($user, $user.username, $recipientMail, $old-dataset, $new-dataset);

        # set in t/webservice.t to avoid sending email
        if not %*ENV<AGRAMMON_TESTING> {
            my $attachment = self.get-pdf-export($user, %params);
            my $subject = %lx<dataset> ~ ": $new-dataset";
            my $format = %lx{'dataset sent'}[0];
            my $msg = sprintf $format, $new-dataset, %params<username>;
            Agrammon::Email.new(
                :to($recipientMail),
                :from('support@agrammon.ch'),
                :$subject,
                :$msg,
                :$attachment,
                :filename($new-dataset.subst(/<-[\w_.-]>/, '', :g) ~ '.pdf')
            ).send;
        }
    }

    method store-dataset-comment(Agrammon::Web::SessionUser $user, Str $name, $comment) {
        return Agrammon::DB::Dataset.new(
            :$user,
            :agrammon-variant(self!variant-for($user)),
            :$name
        ).store-comment($comment);
    }

    method get-tags(Agrammon::Web::SessionUser $user) {
        return Agrammon::DB::Tags.new(:$user).load.list;
    }

    method create-tag(Agrammon::Web::SessionUser $user, Str $name --> Nil) {
        Agrammon::DB::Tag.new(:$user, :$name).create;
    }

    method delete-tag(Agrammon::Web::SessionUser $user, Str $name --> Nil) {
        Agrammon::DB::Tag.new(:$user, :$name).delete;
    }

    method rename-tag(Agrammon::Web::SessionUser $user, Str $old, Str $new --> Nil) {
        Agrammon::DB::Tag.new(:$user, :name($old)).rename($new);
    }

    method set-tag(Agrammon::Web::SessionUser $user, @datasets, Str $tag-name --> Nil) {
        Agrammon::DB::Dataset.new(
            :$user,
            :agrammon-variant(self!variant-for($user)),
        ).set-tag(@datasets, $tag-name);
    }

    method remove-tag(Agrammon::Web::SessionUser $user, @datasets, Str $tag-name --> Nil) {
        Agrammon::DB::Dataset.new(
            :$user,
            :agrammon-variant(self!variant-for($user)),
        ).remove-tag(@datasets, $tag-name);
    }

    method get-input-variables(Agrammon::Web::SessionUser $user?) {
        my $ui-web = $user.defined ?? self!ui-web-for($user) !! $!ui-web;
        return $ui-web.get-input-variables;
    }

    method !get-inputs(Agrammon::Web::SessionUser $user, $dataset-name) {
        my $model     = self!model-for($user);
        my %technical = self!technical-for(self!active-version($user), Str);
        my $input-dist = Agrammon::DataSource::DB.new.read($user.username, $dataset-name,
                self!variant-for($user));
        $input-dist.apply-defaults($model, %technical);
        $input-dist.to-inputs($model.distribution-map)
    }

    method !get-outputs(Agrammon::Web::SessionUser $user, Str $dataset-name) {
        my $model     = self!model-for($user);
        my %technical = self!technical-for(self!active-version($user), Str);
        my $input = self!get-inputs($user, $dataset-name);
        my @validation-errors = validation-errors($model, $input);
        my $results = $!outputs-cache.get-or-calculate: $user.username, $dataset-name, self!active-version($user), -> {
            timed "$dataset-name", {
                $model.run:
                        :$input,
                        :%technical;
            }
        };

        return {
            :$results,
            :@validation-errors,
        };
    }

    # used in method below
    sub add-module-inputs(Str @inputs, Agrammon::Model::Module $module, Str :$instance-name --> Nil) {
        my @input :=  $module.input;
        return unless @input;

        my $module-name = $module.taxonomy;
        if $instance-name {
            my $root   = $module.instance-root;
            my $instance = $root ~ "[$instance-name]";
            $module-name ~~ s/$root/$instance/;
        }
        for @input -> $input {
            my $line = "$module-name;" ~ $input.name ~ ';';
            $line ~= '"' ~ $input.enum.keys.join(';') ~ '"' if $input.enum;
            @inputs.push($line);
        }
    }

    #| Get a CSV formatted template of all model inputs
    #| CSV format has one demo instance for all multi-instance modules.
    method get-input-template($sort, $format, $language) {
        my $model = self.model;
        given $format {
            when 'json' { $model.dump-json($sort, $language) };
            when 'text' { $model.dump($sort, $language) };
            when 'csv'  {
                my @modules := $sort eq 'model' ?? $!model.load-order !! $!model.evaluation-order;
                my Str @inputs;
                for @modules -> $module {
                    if $module.instance-root -> $root {
                        # Multi-instance module
                        my $instance-name = 'Demo';
                        add-module-inputs(@inputs, $module, :$instance-name);
                    }
                    else {
                        # Single instance module
                        add-module-inputs(@inputs, $module);
                    }
                }
                @inputs.join("\n") ~ "\n";
            }
        }
    }

    method get-latex(Str $technical-file, Str $sort) {
        my $model      = self.model;
        my $model-path = $model.path;
        my $sections   = 'description';
        my $model-name = 'Agrammon version6';
        my %technical  = load-technical($model-path, $technical-file);
        create-latex-source(
            $model-name,
            $model,
            $sort,
            $sections,
            :%technical
        ) ~ "\n"
    }

    method get-technical(Str $technical) {
        my $model-path = self.model.path;
        $model-path.IO.&child-secure($technical).slurp
    }

    subset InputFormats  of Str where 'application/json' | 'text/csv';
    subset OutputFormats of Str where 'application/json' | 'text/csv' | 'text/plain' | 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';

    #| Run model from input data as CSV or JSON
    #| and return output formatted as CSV, JSON, or TEXT
    method get-outputs-for-rest(
        Str $simulation-name, Str $dataset-name, $input-data, InputFormats $type,
        :$model-version, :$variants, :$technical-file,
        :$language = 'de', OutputFormats :$format!, :$print-only, :$report-selected, :$user,
        :$include-filters = False, :$all-filters = False, :$compact-output
    ) {
        my $data-source = do given $type {
            when 'text/csv'         { Agrammon::DataSource::CSV.new }
            when 'application/json' { Agrammon::DataSource::JSON.new }
            when 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' { Agrammon::DataSource::Excel.new }
            default { die "Output format '$type' not supported"; }
        }
        my $input = $data-source.load($simulation-name, $dataset-name, $input-data);

        my $model;
        if $model-version {
            my $model-top   = $!cfg.model-top;
            my $model-path  = self.model.path.IO.parent.&child-secure($model-version).&child-secure($model-top);
            my $module      = $model-path.extension('').basename;
            my $module-path = $model-path.parent;
            $model = timed "Load model variant $variants from $model-path", {
                load-model-using-cache($*HOME.add('.agrammon'), $module-path, $module);
            };
        }
        else {
            $model = $!model;
        }
        my %technical = $technical-file
            ?? load-technical(self.model.path, $technical-file)
            !! %!technical-parameters;

        my @validation-errors = validation-errors($model, $input);
        if @validation-errors {
            warn '**** Got ' ~  @validation-errors.elems ~ ' input validation errors' if @validation-errors;
            for @validation-errors {
                note .message;
            }
        }

        $input.apply-defaults($model, %technical);
        my $outputs = $model.run(:$input, :%technical);

        my @print-set = ($print-only).split(',') if $print-only;
        my $result;
        given $format {
            when 'text/csv' {
#                die "CSV output including filters is not yet supported" if $include-filters;
                $result = output-as-csv(
                    $simulation-name, $dataset-name, $model,
                    $outputs, $language, @print-set, $include-filters, :$all-filters
                ) ~ "\n";
            }
            when 'application/json' {
                $result = output-as-json(
                    $model, $outputs, $language, @print-set, $include-filters, :$all-filters,
                    :compact-output( ($compact-output // '') eq 'true')
                );
            }
            when 'text/plain' {
                $result = output-as-text(
                    $model, $outputs, $language, @print-set, $include-filters, :$all-filters
                ) ~ "\n";
            }
            when 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' {
                my $reports = self.get-input-variables<reports>;
                $result = input-output-as-excel(
                    $!cfg, $user, $dataset-name,
                     $model, $outputs,
                     $input,
                     $reports,
                     $language,
                     $report-selected.Int,
                     $include-filters, $all-filters
                );
            }
        }

        return $result;
    }

    #| Run the same uploaded inputs through two model versions (loaded
    #| in-process via the registry) and return a per-output diff as JSON or CSV.
    method compare-versions-for-rest(
        Str $simulation-name, Str $dataset-name, $input-data, Str $type,
        Str :$version-a!, Str :$version-b!, :$technical-file,
        :$language = 'de', :$format = 'application/json', :$user
    ) {
        my $data-source = do given $type {
            when 'text/csv'         { Agrammon::DataSource::CSV.new }
            when 'application/json' { Agrammon::DataSource::JSON.new }
            default { die "Input format '$type' not supported"; }
        }

        my $registry = self!model-registry;
        my $model-a  = $registry.model-for($version-a);
        my $model-b  = $registry.model-for($version-b);

        my %tech-a = self!technical-for($version-a, $technical-file);
        my %tech-b = self!technical-for($version-b, $technical-file);

        # Parse inputs once per version: apply-defaults mutates the input
        # object, so a shared copy would leak version A's defaults into B's run.
        my $input-a = $data-source.load($simulation-name, $dataset-name, $input-data);
        my $input-b = $data-source.load($simulation-name, $dataset-name, $input-data);
        $input-a.apply-defaults($model-a, %tech-a);
        $input-b.apply-defaults($model-b, %tech-b);

        my $out-a = $model-a.run(:input($input-a), technical => %tech-a);
        my $out-b = $model-b.run(:input($input-b), technical => %tech-b);

        my @diff = compare-outputs($out-a, $out-b);

        return $format eq 'text/csv'
            ?? compare-as-csv(@diff, :$version-a, :$version-b)
            !! compare-as-json(@diff, :$version-a, :$version-b);
    }

    method get-output-variables(Agrammon::Web::SessionUser $user, Str $dataset-name) {
        my $outputs = self!get-outputs($user, $dataset-name);
        my $results = $outputs<results>;
        my $validation-errors = $outputs<validation-errors>;
        # Write validation errors to log file for the moment to help debug
        # broken production datasets.
	if $validation-errors {
	    note '**** Got ' ~  $validation-errors.elems ~ ' input validation errors';
            dd 'Validation errors:', $validation-errors;
	    # TODO: deal with validation errors in frontend; needs translations
        }
        # TODO: get with-filters from frontend
        my %gui-output = output-for-gui(self!model-for($user), $results, :include-filters);
        note '**** with-filters for get-output-variables() not yet completely implemented';
        return %gui-output;
    }

    method get-excel-export(Agrammon::Web::SessionUser $user, %params) {
        my $dataset-name    = %params<datasetName>;
        my $language        = %params<language>;
        my $report-selected = %params<reportSelected>.Int;

        my $inputs  = self!get-inputs($user, $dataset-name);
        my $outputs = self!get-outputs($user, $dataset-name)<results>;
        my $reports = self.get-input-variables($user)<reports>;

        my $type = $reports[$report-selected]<type> // '';
        my $with-filters = $type eq 'reportDetailed';
        my $all-filters = $type eq 'reportDetailed';

        input-output-as-excel(
            $!cfg,
            $user,
            $dataset-name,
            self!model-for($user), $outputs, $inputs, $reports,
            $language, $report-selected,
            $with-filters, $all-filters
        );
    }

    method get-pdf-export(Agrammon::Web::SessionUser $user, %params) {
        my $dataset-name    = %params<datasetName>;
        my $language        = %params<language>;
        my $report-selected = %params<reportSelected>.Int;

        my %submission;
        if %params<mode> and %params<mode> eq 'submission' {
            my $sender-name = %params<senderName>;
            # replace URL pseudo-encoded newlines from frontend
            $sender-name ~~ s:g/XXX/\\newline\{\}/;
            my $comment = %params<comment>;
            $comment ~~ s:g/XXX/\\newline\{\}/;
            my $dataset-name = submission-dataset(%params);
            %submission =
                :farm-number(%params<farmNumber>),
                :farm-situation(%params<farmSituation>),
                :$comment,
                :$sender-name,
                :recipient-name(%params<recipientName>),
                :recipient-email(%params<recipientEmail>),
                :$dataset-name;
        }

        my $inputs  = self!get-inputs($user, $dataset-name);
        my $outputs = self!get-outputs($user, $dataset-name)<results>;
        my $reports = self.get-input-variables($user)<reports>;

        my $type = $reports[$report-selected]<type> // '';
        my $with-filters = $type eq 'reportDetailed';
        my $all-filters  = $type eq 'reportDetailed';

        input-output-as-pdf(
            $!cfg,
            $user,
            $dataset-name,
            self!model-for($user), $outputs, $inputs, $reports,
            $language, $report-selected,
            $with-filters, $all-filters, :%submission
       );
    }

    method self-create-account($email, $password, $firstname, $lastname, $org, $language, $role?) {
        my $key = Agrammon::DB::User.new(
            :username($email), :$password,
            :$firstname, :$lastname,
            :organisation($org)
        ).self-create-account($role);
        if not %*ENV<AGRAMMON_TESTING> {
            my $subject = "Agrammon account activation";
            # start link on new line to avoid . at beginning of second line
            # of the encode string (seems to disappear in the received
            # email) ... Fritz, 2025-01-14
            my $url = $!cfg.gui-url;

            my %text = %(
                de => "Klicken Sie auf den folgenden Link, um ihr Agrammon Konto zu aktivieren:",
                en => "Click on the following link to activate your Agrammon account:",
                fr => "Cliquez sur le lien suivant pour activer votre compte Agrammon:",
            );
            my $msg = (%text{$language} // %text<en>) ~ "\n\n$url/activate_account?key=$key";
            Agrammon::Email.new(
                :to($email),
                :from('support@agrammon.ch'),
                :$subject,
                :$msg,
            ).send;
        }
        return $key;
    }

    method create-account($email, $password, $firstname, $lastname, $org, $language, $role?) {
        return Agrammon::DB::User.new(
            :username($email), :$password,
            :$firstname, :$lastname,
            :organisation($org)
        ).create-account($role).username;
    }

    method activate-account($key) {
        my $username= Agrammon::DB::User.new.activate-account($key);
        if $username {
            return $!cfg.gui-url;
        }
        return;
    }

    method change-password(Agrammon::Web::SessionUser $user, Str $old-password, Str $new-password --> Nil) {
        $user.change-password($old-password, $new-password);
    }

    method reset-password($user, Str $email, Str $password, $key?) {
        return $user.reset-password($email, $password, $key);
    }

    method self-reset-password(Str $email, Str $password, Str $language) {
        # note "Service: selfService resetting password for $email";
        my $key = Agrammon::DB::User.new(
            :username($email), :password('dummy')
        ).self-reset-password($password);
        # note "Service: New password set for $email: activation key=$key";
        if not %*ENV<AGRAMMON_TESTING> {
            my $subject = "Agrammon password reset";
            my $url = $!cfg.gui-url;
            my %text = %(
                de => "Klicken Sie auf den folgenden Link, um das Zurücksetzen Ihres Agrammon-Passworts zu bestätigen:",
                en => "Click on the following link to confirm your Agrammon password reset:",
                fr => "Cliquez sur le lien suivant pour confirmer la réinitialisation de votre mot de passe Agrammon:",
            );
            my $msg = (%text{$language} // %text<en>) ~ "\n\n$url/activate_account?key=$key";
            Agrammon::Email.new(
                :to($email),
                :from('support@agrammon.ch'),
                :$subject,
                :$msg,
            ).send;
        }
        return $key;
    }

    method store-data(Agrammon::Web::SessionUser $user, $dataset-name, $variable, $value, @branches?, @options?, $row? --> Nil) {
        my $ds = Agrammon::DB::Dataset.new(
            :$user,
            :agrammon-variant(self!variant-for($user)),
            :name($dataset-name)
        );
        $ds.store-input($variable, $value, @branches, @options);

        $!outputs-cache.invalidate($user.username, $dataset-name);
    }

    method store-input-comment(Agrammon::Web::SessionUser $user, $dataset, $variable, $comment --> Nil) {
        Agrammon::DB::Dataset.new(
            :$user,
            :agrammon-variant(self!variant-for($user)),
            :name($dataset)
        ).store-input-comment($variable, $comment);
    }

    method delete-instance(Agrammon::Web::SessionUser $user, $dataset-name, $variable-pattern, $instance --> Nil) {
        Agrammon::DB::Dataset.new(
            :$user,
            :agrammon-variant(self!variant-for($user)),
            :name($dataset-name)
        ).delete-instance($variable-pattern, $instance);
        $!outputs-cache.invalidate($user.username, $dataset-name);
    }

    method delete-dataset-variables(Agrammon::Web::SessionUser $user, Str $dataset-name, @variables --> Int) {
        my $deleted = Agrammon::DB::Dataset.new(
            :$user,
            :agrammon-variant(self!variant-for($user)),
            :name($dataset-name)
        ).delete-variables(@variables);
        $!outputs-cache.invalidate($user.username, $dataset-name) if $deleted;
        return $deleted;
    }

    method load-branch-data(Agrammon::Web::SessionUser $user, Str $name, %data) {
        return Agrammon::DB::Dataset.new(
            :$user,
            :agrammon-variant(self!variant-for($user)),
            :$name
        ).lookup.load-branch-data(%data<vars>, %data<instance>);
    }

    method store-branch-data(Agrammon::Web::SessionUser $user, Str $name, %data) {
        Agrammon::DB::Dataset.new(
            :$user,
            :agrammon-variant(self!variant-for($user)),
            :$name
        ).lookup.store-branch-data(%data<vars>, %data<instance>, %data<options>, %data<data>);
        $!outputs-cache.invalidate($user.username, $name);
    }

    method rename-instance(Agrammon::Web::SessionUser $user, Str $dataset-name, Str $old-instance, Str $new-instance, Str $variable-pattern --> Nil) {
        Agrammon::DB::Dataset.new(
            :$user,
            :agrammon-variant(self!variant-for($user)),
            :name($dataset-name)
        ).rename-instance($old-instance, $new-instance, $variable-pattern);
    }

    method order-instances(Agrammon::Web::SessionUser $user, Str $dataset-name, @instances) {
        Agrammon::DB::Dataset.new(
            :$user,
            :agrammon-variant(self!variant-for($user)),
            :name($dataset-name)
        ).order-instances(@instances);
    }

    method upload-dataset(Agrammon::Web::SessionUser $user, Str $dataset-name, $content, $comment) {
        Agrammon::DB::Dataset.new(
            :$user,
            :agrammon-variant(self!variant-for($user)),
            :name($dataset-name),
            :$comment
        ).create.upload-data($content);
    }

    sub submission-dataset(%params --> Str) {
        %params<farmNumber>    ~ ', ' ~
        %params<farmSituation> ~ ', ' ~
        %params<username>      ~ ', ' ~
        %params<datasetName>   ~ ', ' ~
        timestamp
    }

}
