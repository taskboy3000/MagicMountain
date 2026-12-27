use Modern::Perl;
use Test::More;

use FindBin;
use lib ("$FindBin::Bin/../lib", "$FindBin::Bin/lib");
use TestWorld;

# Standard fixture: player with one test_artifact_001 shed item.
sub setup {
    my ($t) = TestWorld->create(
        char => { ap => 15, ap_max => 15 },
        shed => [ {
            artifact_id => 'test_artifact_001',
            original_value => 20, decayed_value => 20,
            estimated_value_min => 16, estimated_value_max => 24,
        } ],
    );
    return $t;
}

# A world with a full five-faction influence spread (mountain dominance
# chart needs more than the default single faction).
sub setup_with_dominance {
    my ($t) = TestWorld->create(
        char   => { ap => 15, ap_max => 15 },
        season => {
            faction_state => {
                syndicate      => { influence => 50 },
                purifiers      => { influence => 30 },
                faculty        => { influence => 20 },
                libremount     => { influence => 10 },
                revelationists => { influence =>  5 },
            },
        },
    );
    return $t;
}

sub _csrf { my $t = shift; $t->tx->res->json->{csrf_token} // '' }

subtest 'player fragment returns status panel' => sub {
    my $t = setup;
    my $csrf = _csrf($t);

    $t->get_ok('/player?_format=fragment')
      ->status_is(200)
      ->content_like(qr{OPERATOR})
      ->content_like(qr{player});
};

subtest 'player fragment returns 204 when no character' => sub {
    my ($t) = TestWorld->create(username => 'lonely', no_char => 1);
    $t->get_ok('/player?_format=fragment')->status_is(204);
};

# subtest 'season fragment returns season info' => sub {
#     my $t = setup;
#     $t->get_ok('/season?_format=fragment')
#       ->status_is(200)
#       ->content_like(qr{Test})
#       ->content_like(qr{DAY 1 OF 30});
# };

subtest 'crier fragment returns bulletin' => sub {
    my $t = setup;
    $t->get_ok('/crier?_format=fragment')
      ->status_is(200)
      ->content_like(qr{TOWN CRIER});
};

subtest 'idle fragment returns standby panel' => sub {
    my $t = setup;
    $t->get_ok('/idle?_format=fragment')
      ->status_is(200)
      ->content_like(qr{STANDBY})
      ->content_like(qr{nav bar});
};

subtest 'prospecting fragment returns 204 when idle' => sub {
    my $t = setup;
    $t->get_ok('/prospecting?_format=fragment')->status_is(204);
};

subtest 'market fragment returns 204 when idle' => sub {
    my $t = setup;
    $t->get_ok('/market?_format=fragment')->status_is(204);
};

subtest 'shed fragment returns ledger' => sub {
    my $t = setup;
    $t->get_ok('/shed?_format=fragment')
      ->status_is(200)
      ->content_like(qr{SALVAGE LEDGER})
      ->content_like(qr{test_artifact_001});
};

subtest 'shed fragment has no offer buttons when market idle' => sub {
    my $t = setup;
    $t->get_ok('/shed?_format=fragment')
      ->status_is(200)
      ->content_unlike(qr{offer-btn});
};

subtest 'shed fragment shows offer buttons when market active' => sub {
    my $t = setup;
    my $csrf = _csrf($t);
    $t->post_ok('/market/begin' => {'X-CSRF-Token' => $csrf})->status_is(200);
    $t->get_ok('/shed?_format=fragment')
      ->status_is(200)
      ->content_like(qr{offer-btn});
};

subtest 'skills fragment returns training records' => sub {
    my $t = setup;
    $t->get_ok('/skills?_format=fragment')
      ->status_is(200)
      ->content_like(qr{CERT STORE});
};

subtest 'factions fragment shows mountain dominance chart' => sub {
    my $t = setup_with_dominance;
    $t->get_ok('/factions?_format=fragment')
      ->status_is(200)
      ->content_like(qr{mm-mountain-raster-row}ms, 'mountain chart raster row')
      ->content_like(qr{data-reference-id="faction_syndicate"}, 'syndicate reference link')
      ->content_like(qr{data-reference-id="faction_purifiers"}, 'purifiers reference link')
      ->content_like(qr{\x{2588}}, 'raster solid block present')
      ->content_like(qr{title="The Syndicate \(AKA: SYND\.8TE\)}, 'syndicate icon title');
};

subtest 'leaderboard fragment returns rankings' => sub {
    my $t = setup;
    $t->get_ok('/leaderboard?_format=fragment')
      ->status_is(200)
      ->content_like(qr{RANKINGS});
};

done_testing;