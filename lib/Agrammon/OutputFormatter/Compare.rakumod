use v6;
use Agrammon::Outputs;
use Agrammon::OutputFormatter::Util;
use JSON::Fast;

unit module Agrammon::OutputFormatter::Compare;

#| Flatten an Outputs tree into a key => value map, using the same module /
#| instance / output-name walk as the text formatter so comparison keys line
#| up with how outputs are displayed elsewhere.
sub flatten-outputs(Agrammon::Outputs $outputs --> Hash) {
    my %flat;
    for sorted-kv($outputs.get-outputs-hash) -> $module, $_ {
        when Hash {
            for sorted-kv($_) -> $output, $value {
                %flat{"$module\::$output"} = flat-value($value);
            }
        }
        when Array {
            for sorted-kv($_) -> $instance-id, %instance-outputs {
                for sorted-kv(%instance-outputs) -> $fq-name, %values {
                    my $q-name = module-with-instance($module, $instance-id, $fq-name);
                    for sorted-kv(%values) -> $output, $value {
                        %flat{"$q-name\::$output"} = flat-value($value);
                    }
                }
            }
        }
    }
    return %flat;
}

#| Compare the outputs of two model runs over the same inputs. Returns one row
#| per output (union of both sides), sorted by key:
#|   %( :key, :value-a, :value-b, :delta, :status )
#| status is same | changed | only-a | only-b. delta is value-b - value-a when
#| both sides are present, otherwise Nil.
sub compare-outputs(Agrammon::Outputs $outputs-a, Agrammon::Outputs $outputs-b --> Array) is export {
    my %a := flatten-outputs($outputs-a);
    my %b := flatten-outputs($outputs-b);

    my @diff;
    for (%a.keys, %b.keys).flat.unique.sort -> $key {
        my $has-a = %a{$key}:exists;
        my $has-b = %b{$key}:exists;
        my $value-a = $has-a ?? %a{$key} !! Nil;
        my $value-b = $has-b ?? %b{$key} !! Nil;

        my ($delta, $status);
        if $has-a && $has-b {
            $delta  = $value-b - $value-a;
            $status = $value-a == $value-b ?? 'same' !! 'changed';
        }
        elsif $has-a {
            ($delta, $status) = Nil, 'only-a';
        }
        else {
            ($delta, $status) = Nil, 'only-b';
        }

        @diff.push: %( :$key, :$value-a, :$value-b, :$delta, :$status );
    }
    return @diff;
}

#| Serialize a comparison (from compare-outputs) as JSON.
sub compare-as-json(@diff, Str :$version-a, Str :$version-b --> Str) is export {
    to-json %(
        versionA   => $version-a,
        versionB   => $version-b,
        comparison => [ @diff.map: {
            %(
                key    => .<key>,
                valueA => .<value-a>,
                valueB => .<value-b>,
                delta  => .<delta>,
                status => .<status>,
            )
        } ],
    );
}

#| Serialize a comparison (from compare-outputs) as semicolon-separated CSV.
#| version-a / version-b are accepted for a symmetric signature with the JSON
#| serializer; the column layout itself is version-agnostic.
sub compare-as-csv(@diff, Str :$version-a, Str :$version-b --> Str) is export {
    my @rows = 'key;valueA;valueB;delta;status';
    for @diff -> $r {
        @rows.push: (
            $r<key>,
            $r<value-a> // '',
            $r<value-b> // '',
            $r<delta>   // '',
            $r<status>,
        ).join(';');
    }
    return @rows.join("\n");
}
