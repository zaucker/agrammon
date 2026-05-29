use v6;
use Agrammon::Model;
use Agrammon::ModelCache;
use Agrammon::UI::Web;

#| Resolves and caches model versions in a single process. Both the
#| cross-version compare feature and (later) the GUI version selector ask the
#| registry for the model belonging to a given version string; the configured
#| deployment version is served from the already-loaded default model.
#|
#| Versions are laid out as sibling directories under `versions-root`, each
#| containing the model tree whose top module is `model-top` (e.g. End.nhd) —
#| the same layout the REST runModel path already assumes.
class Agrammon::ModelRegistry {
    has Agrammon::Model $.default-model is required;
    has Str             $.default-version is required;
    has IO::Path        $.versions-root is required;
    has Str             $.model-top is required;
    has IO::Path        $.cache-dir   = $*HOME.add('.agrammon');
    #| ($model-dir, $module) --> Agrammon::Model. Overridable for testing.
    has                 &.loader      = sub ($model-dir, $module) {
        load-model-using-cache($*HOME.add('.agrammon'), $model-dir, $module);
    };

    has %!cache;
    has %!ui-web-cache;

    method model-for(Str $version --> Agrammon::Model) {
        return $!default-model
            if !$version.defined || $version eq '' || $version eq $!default-version;

        return %!cache{$version} //= do {
            my $model-dir = $!versions-root.add($version);
            my $module    = $!model-top.IO.extension('').basename;
            &!loader($model-dir, $module);
        };
    }

    #| The UI::Web for a version, bound to that version's model and cached so
    #| repeated per-request lookups don't rebuild it.
    method ui-web-for(Str $version --> Agrammon::UI::Web) {
        my $key = (!$version.defined || $version eq '') ?? $!default-version !! $version;
        return %!ui-web-cache{$key} //= Agrammon::UI::Web.new(:model(self.model-for($version)));
    }
}
