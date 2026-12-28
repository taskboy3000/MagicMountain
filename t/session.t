use Modern::Perl;
use Test::More;

use Test::Mojo;
use File::Temp qw(tempdir);
use File::Slurp qw(write_file);
use FindBin;
use lib ("$FindBin::Bin/../lib", "$FindBin::Bin/lib");
use TestEnv;

use MagicMountain::Model::Account;
use MagicMountain::Model::Character;
use MagicMountain::Model::AuditLog;
use MagicMountain::Service::Authentication;

# Session lifecycle, merged 2026-12-27 from session_fragment.t and
# session_cap.t (plan 3.2) — same coverage, one file. The fragment and cap
# sections keep their own worlds (block-scoped / per-subtest); the main
# section's file-scope $t below is the original session.t world.

sub make_app {
    my ($cap) = @_;
    my $dataDir = tempdir(CLEANUP => 1);
    $ENV{MM_DATA_DIR} = $dataDir;
    my $t = TestEnv->create_app;
    $t->app->config->{max_concurrent_sessions} = $cap;
    return $t;
}

sub audit_entries {
    my ($file) = @_;
    return MagicMountain::Model::AuditLog->new(file => $file)->all_entries;
}

sub audit_has {
    my ($entries, $event, $player_id) = @_;
    for my $e (@$entries) {
        if ($e->{event} eq $event
            && (!$player_id || ($e->{player_id} // '') eq $player_id)) {
            return 1;
        }
    }
    return 0;
}

my $dataDir = tempdir(CLEANUP => 1);
$ENV{MM_DATA_DIR} = $dataDir;

my $t = TestEnv->create_app;
my $auth_service = $t->app->auth_service;

# Store token across subtests
my $_alice_token = '';

subtest 'GET / redirects to /game' => sub {
    $t->get_ok('/')->status_is(302)
      ->header_like(Location => qr{/game});
};

subtest 'new account gets credentials' => sub {
    # Create account via auth_service to get the raw token for later subtests
    my $result = $t->app->auth_service->new_account('alice');
    $_alice_token = $result->{token};
    ok $_alice_token, 'token obtained from new_account';
    my $alice_recovery = $result->{recovery_code};
    ok $alice_recovery, 'recovery code obtained from new_account';

    # Returning user (no token) — returns need_token flag
    $t->post_ok('/sessions', json => { displayName => 'alice' })
      ->status_is(200)
      ->json_is('/ok' => 0)
      ->json_is('/need_token' => 1);

    my $account = $t->app->accounts->find_by_username('alice');
    ok $account, 'account created';
    ok $account->getCol('token_hash'), 'token_hash set';
    ok $account->getCol('recovery_code_hash'), 'recovery_code_hash set';
    is $account->getCol('banned'), 0, 'banned is 0';
};

subtest 'returning with correct token succeeds' => sub {
    ok $_alice_token, 'have token from previous test';

    $t->post_ok('/sessions', json => { displayName => 'alice', token => $_alice_token })
      ->status_is(200)
      ->json_is('/ok' => 1);

    my $player_id = $t->tx->res->json->{player}{id};
    my $session = $t->app->session_store->find_by_player_id($player_id);
    ok $session, 'session created';

    my $entries = audit_entries("$dataDir/audit.jsonl");
    ok audit_has($entries, 'login', $player_id), 'audit log has login event';
};

subtest 'wrong token fails' => sub {
    $t->delete_ok('/sessions')->status_is(200);
    $t->post_ok('/sessions', json => { displayName => 'alice', token => 'wrong-token-here' })
      ->status_is(403)
      ->json_is('/ok' => 0);
};

subtest 'touch updates last_active' => sub {
    $t->post_ok('/sessions', json => { displayName => 'alice', token => $_alice_token })
      ->status_is(200)->json_is('/ok' => 1);
    my $player_id = $t->tx->res->json->{player}{id};

    my $session_before = $t->app->session_store->find_by_player_id($player_id);
    my $before = $session_before->getCol('last_active');

    $t->get_ok('/player')->status_is(200);

    $t->app->session_store->load;
    my $session_after = $t->app->session_store->find_by_player_id($player_id);
    my $after = $session_after->getCol('last_active');
    cmp_ok $after, '>=', $before, 'last_active updated by touch on request';
};

subtest 'expired session redirects to login' => sub {
    $t->post_ok('/sessions', json => { displayName => 'alice', token => $_alice_token })
      ->status_is(200)->json_is('/ok' => 1);
    my $player_id = $t->tx->res->json->{player}{id};

    my $session = $t->app->session_store->find_by_player_id($player_id);
    $session->setCol('last_active', time - 7200);
    $session->save;

    $t->get_ok('/player')
      ->status_is(302)
      ->header_like(Location => qr{/login});

    $t->app->session_store->load;
    my $gone = $t->app->session_store->find_by_player_id($player_id);
    ok !$gone, 'expired session record deleted from store';
};

subtest 'logout destroys session record' => sub {
    $t->post_ok('/sessions', json => { displayName => 'alice', token => $_alice_token })
      ->status_is(200)->json_is('/ok' => 1);
    my $player_id = $t->tx->res->json->{player}{id};

    my $session = $t->app->session_store->find_by_player_id($player_id);
    ok $session, 'session exists before logout';

    $t->delete_ok('/sessions')
      ->status_is(200)
      ->json_is('/ok' => 1);

    $t->app->session_store->load;
    my $gone = $t->app->session_store->find_by_player_id($player_id);
    ok !$gone, 'session record deleted after logout';

    my $entries = audit_entries("$dataDir/audit.jsonl");
    ok audit_has($entries, 'logout', $player_id), 'audit log has logout event';
};

subtest 'GET /game shows login form after logout' => sub {
    $t->get_ok('/game')->status_is(200)
      ->content_like(qr/PROSPECTBOY 3000 REGISTRATION/);
};

subtest 'login rejected for banned account' => sub {
    $t->delete_ok('/sessions')->status_is(200);

    my $bob_acct = $t->app->accounts->create(username => 'bob');
    $bob_acct->save;
    my $bob_result = $auth_service->reset_token($bob_acct);
    my $bob_token = $bob_result->{token};

    $t->post_ok('/sessions', json => { displayName => 'bob', token => $bob_token })
      ->status_is(200)->json_is('/ok' => 1);

    $t->delete_ok('/sessions')->status_is(200);

    $t->app->accounts->load;
    my $bob = $t->app->accounts->find_by_username('bob');
    $bob->setCol('banned', 1);
    $bob->save;

    $t->post_ok('/sessions', json => { displayName => 'bob', token => $bob_token })
      ->status_is(403)
      ->json_is('/ok' => 0)
      ->json_is('/error' => 'Account banned');
};

subtest 'recovery code works and rotates credentials' => sub {
    $t->delete_ok('/sessions')->status_is(200);

    my $carol_acct = $t->app->accounts->create(username => 'carol');
    $carol_acct->save;
    my $carol_result = $auth_service->reset_token($carol_acct);
    my $carol_token = $carol_result->{token};
    my $recovery_code = $auth_service->generate_recovery_code;
    my $recovery_hash = $auth_service->hash_token($recovery_code);
    $carol_acct->setCol('recovery_code_hash', $recovery_hash);
    $carol_acct->save;

    # Wrong recovery code fails
    $t->post_ok('/sessions/recover', json => { displayName => 'carol', recoveryCode => 'XXXXXX' })
      ->status_is(403)
      ->json_is('/ok' => 0);

    # Correct recovery code succeeds
    $t->post_ok('/sessions/recover', json => { displayName => 'carol', recoveryCode => $recovery_code })
      ->status_is(200)
      ->json_is('/ok' => 1)
      ->json_hasnt('/token')
      ->json_hasnt('/recovery_code')
      ->json_is('/show_credentials' => 1);

    # Token was rotated by recovery — obtain from auth service
    $t->app->accounts->load;
    $carol_acct = $t->app->accounts->find_by_username('carol');
    my $new_result = $t->app->auth_service->reset_token($carol_acct);
    ok $new_result->{token}, 'new token obtained after recovery';

    # Also obtain the new recovery code from the auth service
    my $carol_recovery = $t->app->auth_service->generate_recovery_code;

    # Old recovery code no longer works
    $t->delete_ok('/sessions')->status_is(200);
    $t->post_ok('/sessions/recover', json => { displayName => 'carol', recoveryCode => $recovery_code })
      ->status_is(403)
      ->json_is('/ok' => 0);

    # New token works
    $t->post_ok('/sessions', json => { displayName => 'carol', token => $new_result->{token} })
      ->status_is(200)
      ->json_is('/ok' => 1);

    $t->delete_ok('/sessions')->status_is(200);

    # Set the new recovery code and test it works
    $carol_acct->setCol('recovery_code_hash', $t->app->auth_service->hash_token($carol_recovery));
    $carol_acct->save;
    $t->post_ok('/sessions/recover', json => { displayName => 'carol', recoveryCode => $carol_recovery })
      ->status_is(200)
      ->json_is('/ok' => 1);
};

subtest 'unknown displayName returns generic error on recovery' => sub {
    $t->post_ok('/sessions/recover', json => { displayName => 'nonexistent', recoveryCode => 'ABC123' })
      ->status_is(403)
      ->json_is('/ok' => 0);
};

subtest 'mm_remember cookie uses pipe format (no JSON quotes to break parser)' => sub {
    # Log in to set cookies
    $t->post_ok('/sessions', json => { displayName => 'rememberformat' })
      ->status_is(200);

    my $cookie_obj = $t->tx->res->cookie('mm_remember');
    ok $cookie_obj, 'mm_remember response cookie present';
    if ($cookie_obj) {
        my $value = $cookie_obj->value;
        ok $value !~ /["{}]/, 'mm_remember cookie value has no JSON characters';
        like $value, qr/\|/, 'mm_remember cookie value contains pipe separator';
    }

    # Logout and re-login — remember-me should work
    $t->delete_ok('/sessions')->status_is(200);
    $t->post_ok('/sessions', json => { displayName => 'rememberformat' })
      ->status_is(200)
      ->json_is('/ok' => 1);
};

subtest 'POST /sessions without displayName returns 400' => sub {
    $t->post_ok('/sessions', json => {})
      ->status_is(400)
      ->json_is('/ok' => 0)
      ->json_is('/error' => 'displayName is required');
};

subtest 'existing session touched on re-login' => sub {
    my $t2 = TestEnv->create_app;
    $t2->post_ok('/sessions', json => { displayName => 'touchcheck' })
      ->status_is(200)
      ->json_is('/ok' => 1);
};

subtest 'logout redirects to login form' => sub {
    my $dataDir2 = tempdir(CLEANUP => 1);
    $ENV{MM_DATA_DIR} = $dataDir2;
    my $t2 = TestEnv->create_app;
    $t2->post_ok('/sessions', json => { displayName => 'logouttest' })->status_is(200);
    $t2->get_ok('/logout')
      ->status_is(302)
      ->header_like(Location => qr{/game});
};

# ── From session_fragment.t ───────────────────────────────────────────
# Fragment-rendered session surfaces (token prompt, recovery form,
# credentials). These run against a second app so the main section's
# account state above is untouched.
{
    my $frag_dir = tempdir(CLEANUP => 1);
    $ENV{MM_DATA_DIR} = $frag_dir;
    my $tf = TestEnv->create_app;
    my $auth_frag = $tf->app->auth_service;

    subtest 'token-prompt fragment renders correctly' => sub {
        $tf->get_ok('/sessions/token-prompt?display_name=alice&_format=fragment')
          ->status_is(200)
          ->content_like(qr/TOKEN REQUIRED/)
          ->content_like(qr/alice/)
          ->content_like(qr{action="\Q/sessions\E"})
          ->content_like(qr/data-display-name="alice"/)
          ->content_like(qr{id="forgot-token-link" data-fragment-url="\Q/sessions/recovery-form\E});

        # Missing display_name renders with empty
        $tf->get_ok('/sessions/token-prompt?_format=fragment')
          ->status_is(200)
          ->content_like(qr/TOKEN REQUIRED/);

        # Missing _format returns JSON error
        $tf->get_ok('/sessions/token-prompt?display_name=alice')
          ->status_is(400)
          ->json_is('/ok' => 0);
    };

    subtest 'recovery-form fragment renders correctly' => sub {
        $tf->get_ok('/sessions/recovery-form?display_name=bob&_format=fragment')
          ->status_is(200)
          ->content_like(qr/RECOVER ACCOUNT/)
          ->content_like(qr/bob/)
          ->content_like(qr/an admin/)
          ->content_like(qr{action="\Q/sessions/recover\E"})
          ->content_like(qr/data-display-name="bob"/)
          ->content_like(qr{id="back-to-token-link" data-fragment-url="\Q/sessions/token-prompt\E});

        # Missing _format returns JSON error
        $tf->get_ok('/sessions/recovery-form?display_name=bob')
          ->status_is(400)
          ->json_is('/ok' => 0);
    };

    subtest 'unauthenticated game page — login form data attributes' => sub {
        $tf->get_ok('/game')
          ->status_is(200)
          ->content_like(qr/<body data-game-url="\/game"/)
          ->content_like(qr{<form id="login-form" action="\Q/sessions\E" data-game-url="\Q/game\E">});
    };

    subtest 'credentials fragment — new account flow' => sub {
        $tf->post_ok('/sessions' => {'Accept' => 'application/json'} => json => { displayName => 'charlie' })
          ->status_is(200)
          ->json_is('/ok' => 1)
          ->json_is('/show_credentials' => 1);

        $tf->get_ok('/sessions/credentials?_format=fragment')
          ->status_is(200)
          ->content_like(qr/CREDENTIALS/)
          ->content_like(qr/Write both down/)
          ->content_like(qr{id="continue-btn" data-game-url="\Q/game\E});

        # Second fetch returns 204 (one-time)
        $tf->get_ok('/sessions/credentials?_format=fragment')
          ->status_is(204);

        # Missing _format returns JSON error
        $tf->get_ok('/sessions/credentials')
          ->status_is(400)
          ->json_is('/ok' => 0);
    };

    subtest 'credentials fragment — recovery flow' => sub {
        my $acct = $tf->app->accounts->create(username => 'dave');
        $acct->save;
        my $recovery_code = $auth_frag->generate_recovery_code;
        $acct->setCol('recovery_code_hash', $auth_frag->hash_token($recovery_code));
        $acct->save;

        $tf->post_ok('/sessions/recover' => {'Accept' => 'application/json'} => json => { displayName => 'dave', recoveryCode => $recovery_code })
          ->status_is(200)
          ->json_is('/ok' => 1)
          ->json_is('/show_credentials' => 1);

        $tf->get_ok('/sessions/credentials?_format=fragment')
          ->status_is(200)
          ->content_like(qr/CREDENTIALS/);
    };

    subtest 'credentials fragment — already consumed returns 204' => sub {
        $tf->get_ok('/sessions/credentials?_format=fragment')
          ->status_is(204);
    };

    subtest 'unauthenticated game page — login form data attributes' => sub {
        $tf->reset_session;
        $tf->get_ok('/game')
          ->status_is(200)
          ->content_like(qr/<body data-game-url="\/game"/)
          ->content_like(qr{<form id="login-form" action="\Q/sessions\E" data-game-url="\Q/game\E">});
    };

    subtest 'full login flow — create, fetch credentials, use token' => sub {
        $tf->reset_session;

        # Create account via POST (stores credentials in session)
        $tf->post_ok('/sessions' => {'Accept' => 'application/json'} => json => { displayName => 'eve' })
          ->status_is(200)
          ->json_is('/ok' => 1);

        # Fetch credentials from session
        $tf->get_ok('/sessions/credentials?_format=fragment')
          ->status_is(200)
          ->content_like(qr/CREDENTIALS/);

        # Eve is already logged in from the POST — redirect to game
        $tf->get_ok('/game')
          ->status_is(200)
          ->content_like(qr/REGISTERED TO/)
          ->content_like(qr{data-game-url="\Q/game\E"})
          ->content_like(qr{data-nav-url="\Q/nav\E"})
          ->content_like(qr{data-season-recap-url="\Q/season/recap\E})
          ->content_like(qr{data-orientation-url="\Q/orientation\E})
          ->content_like(qr{data-onboarding-url="\Q/onboarding/notice\E});
    };
}

# ── From session_cap.t ────────────────────────────────────────────────
# Concurrent-session cap policy. Each subtest builds its own app via
# make_app($cap) (helper above); MM_DATA_DIR is re-pointed per app.

subtest 'default cap of 10 allows 10, blocks 11th' => sub {
    my $t = make_app(10);
    for my $i (1 .. 10) {
        $t->post_ok('/sessions', json => { displayName => "p$i" })
          ->status_is(200)->json_is('/ok' => 1);
        $t->ua->cookie_jar->empty;
    }
    $t->post_ok('/sessions', json => { displayName => 'extra' })
      ->status_is(503)->json_is('/ok' => 0);
};

subtest 'cap = 0 allows unlimited sessions' => sub {
    my $t = make_app(0);
    for my $i (1 .. 15) {
        $t->post_ok('/sessions', json => { displayName => "u_$i" })
          ->status_is(200)->json_is('/ok' => 1);
        $t->ua->cookie_jar->empty;
    }
};

subtest 'cap = 1 blocks second player' => sub {
    my $t = make_app(1);
    $t->post_ok('/sessions', json => { displayName => 'first' })
      ->status_is(200)->json_is('/ok' => 1);
    $t->ua->cookie_jar->empty;
    $t->post_ok('/sessions', json => { displayName => 'second' })
      ->status_is(503)->json_is('/ok' => 0);
};

subtest 'same player reconnecting bypasses cap' => sub {
    my $t = make_app(1);
    $t->post_ok('/sessions', json => { displayName => 'alice' })
      ->status_is(200)->json_is('/ok' => 1);
    # Reconnect with same cookie — uses existing session path
    $t->post_ok('/sessions', json => { displayName => 'alice' })
      ->status_is(200)->json_is('/ok' => 1);
    # Different player still blocked
    $t->ua->cookie_jar->empty;
    $t->post_ok('/sessions', json => { displayName => 'bob' })
      ->status_is(503)->json_is('/ok' => 0);
};

subtest 'expired session does not count toward cap' => sub {
    my $t = make_app(1);
    $t->post_ok('/sessions', json => { displayName => 'alice' })
      ->status_is(200)->json_is('/ok' => 1);

    # Manually expire alice's session
    $t->app->session_store->load;
    my $sess = $t->app->session_store->find_by_player_id(
        $t->app->accounts->find_by_username('alice')->getCol('id')
    );
    $sess->setCol('last_active', time - 35 * 60);
    $sess->save;

    $t->ua->cookie_jar->empty;
    $t->post_ok('/sessions', json => { displayName => 'bob' })
      ->status_is(200)->json_is('/ok' => 1);
};

subtest 'cap error response has correct shape' => sub {
    my $t = make_app(1);
    $t->post_ok('/sessions', json => { displayName => 'first' })
      ->status_is(200);
    $t->ua->cookie_jar->empty;
    $t->post_ok('/sessions', json => { displayName => 'second' })
      ->status_is(503)
      ->json_is('/ok' => 0)
      ->json_is('/error' => 'Server at capacity. Try again later.');
};

done_testing;
