use v6;
use Cro::HTTP::Auth;
use Agrammon::DB;
use Agrammon::DB::User;

class Agrammon::Web::SessionUser is Agrammon::DB::User does Cro::HTTP::Auth {
    has Bool $.logged-in = False;
    has Str $.sudo-username;
    #| The model version the user is currently working in (GUI version
    #| selector). Undefined means "use the deployment default"; resolved by
    #| the web service. Persisted across requests via to-json/from-json.
    has Str $.working-version;

    method set-working-version(Str $version --> Nil) {
        $!working-version = $version;
    }

    method auth($username, $password, $sudo-username, $cfg) {
        if $sudo-username {
            die X::Agrammon::DB::User::MayNotSudo.new(:username($sudo-username)) unless self.may-sudo;
            $!sudo-username = $sudo-username;
        }
        else {
            $!logged-in = self.password-is-valid($username, $password);
            die X::Agrammon::DB::User::InvalidLogin.new unless $!logged-in;
        }

        self.set-username($username);
        self.load;
        self.with-db: -> $db {
                $db.query(q:to/SQL/, $.id, $!sudo-username, "$cfg<guiVariant>::$cfg<modelVariant>");
                    INSERT INTO login (login_pers, login_sudouser, login_variant)
                    VALUES ($1, $2, $3)
                SQL
                # die X::Agrammon::DB::User::CreateFailed.new(:$!username) unless $ret.rows;
        }
        return self;
    }

    method logout() {
        my $old-username;
        if $!sudo-username {
            $old-username = self.username;
            self.set-username($!sudo-username);
            self.load;
            $!sudo-username = Nil;
        }
        else {
            $!logged-in = False;
        }
        return $old-username;
    }

    method may-sudo {
        return $!logged-in && self.role.name eq 'admin' | 'support';
    }

    # Add what's needed to be persisted to database
    method to-json() {
        {
            :$!logged-in, :$.username,
            |(:$!sudo-username   if $!sudo-username),
            |(:$!working-version if $!working-version),
        }
    }

    method from-json((:$logged-in = False, :$username = Str, :$sudo-username = Str, :$working-version = Str)) {
        self.new(:$logged-in, :$username, :$sudo-username, :$working-version).load
    }

}
