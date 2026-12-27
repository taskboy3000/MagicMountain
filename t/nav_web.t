use Modern::Perl;
use Test::More;

use FindBin;
use lib ("$FindBin::Bin/../lib", "$FindBin::Bin/lib");
use TestWorld;

# Standard shed item for the nav fixtures (bazaar-active stock).
my %COG = (
    artifact_id => 'test_cog',
    original_value => 10, decayed_value => 10,
    estimated_value_min => 8, estimated_value_max => 12,
);

sub setup_idle {
    my ($t) = TestWorld->create(
        char => { ap => 15, ap_max => 15, onboarding => 15 },
        shed => [ { %COG } ],
    );
    return $t;
}

sub setup_no_ap {
    my ($t) = TestWorld->create(
        username => 'tired',
        char     => { ap => 0, ap_max => 15, onboarding => 15 },
    );
    return $t;
}

sub setup_empty_shed {
    my ($t) = TestWorld->create(
        username => 'empty',
        char     => { ap => 15, ap_max => 15, onboarding => 15 },
    );
    return $t;
}

sub setup_prospecting {
    my ($t, $w) = TestWorld->create(
        username => 'prospector',
        char     => { ap => 15, ap_max => 15, onboarding => 15 },
    );
    $t->post_ok('/prospecting/begin' => {'X-CSRF-Token' => $w->{csrf}})->status_is(200);
    return $t;
}

sub setup_market {
    my ($t, $w) = TestWorld->create(
        username => 'trader',
        char     => { ap => 15, ap_max => 15, onboarding => 15 },
        shed     => [ { %COG } ],
    );
    $t->post_ok('/market/begin' => { 'X-CSRF-Token' => $w->{csrf} })->status_is(200);
    return $t;
}

# Trader with a banned-trait item in the shed (market visit started by the
# caller). Pawn eligibility must respect the one-activity-at-a-time guard
# even when AP and banned stock are available (regression: pawn tab used to
# stay active, its ledger offered PAWN buttons, every offer 400'd, and the
# silent reload bounced the player back to the market tab).
sub setup_market_with_banned {
    my ($t) = TestWorld->create(
        username => 'fence',
        season   => { faction_climate => { banned_traits => ['restricted'] } },
        char     => { ap => 15, ap_max => 15, onboarding => 15 },
        shed     => [ { %COG, behaviors => ['restricted'] } ],
    );
    return $t;
}

sub _csrf { my $t = shift; $t->tx->res->json->{csrf_token} // '' }

subtest 'idle state — all tabs active' => sub {
    my $t = setup_idle;
    $t->get_ok('/nav')
      ->status_is(200)
      ->json_is('/current_view', 'home')
      ->json_has('/primary_tabs')
      ->json_has('/primary_fragment_url')
      ->json_has('/secondary_fragment_url')
      ->json_has('/context');

    my $json = $t->tx->res->json;
    for my $tab (@{ $json->{primary_tabs} }) {
        next if $tab->{id} eq q{pawn};
        is $tab->{active}, 1, "tab $tab->{id} is active in idle"
            or diag explain $tab;
        if ($tab->{id} eq 'prospect' || $tab->{id} eq 'bazaar') {
            ok $tab->{action_url}, "tab $tab->{id} has action_url";
        } else {
            ok !exists($tab->{action_url}), "tab $tab->{id} has no action_url";
            ok !exists($tab->{fragment_url}), "tab $tab->{id} has no fragment_url — triggers applyNav, not handleFragmentFetch";
        }
    }
};

subtest 'idle no AP — bazaar inactive' => sub {
    my $t = setup_no_ap;
    $t->get_ok('/nav')
      ->status_is(200)
      ->json_is('/current_view', 'home');

    my $json = $t->tx->res->json;
    my ($bazaar) = grep { $_->{id} eq 'bazaar' } @{ $json->{primary_tabs} };
    ok !$bazaar->{active}, 'bazaar inactive when no AP';
    is $bazaar->{reason}, 'No AP remaining', 'correct reason';

    my ($prospect) = grep { $_->{id} eq 'prospect' } @{ $json->{primary_tabs} };
    ok !$prospect->{active}, 'prospect inactive when no AP';
    is $prospect->{reason}, 'Not enough AP (2 required)', 'correct reason for prospect';
};

subtest 'idle empty shed — bazaar inactive' => sub {
    my $t = setup_empty_shed;
    $t->get_ok('/nav')
      ->status_is(200)
      ->json_is('/current_view', 'home');

    my $json = $t->tx->res->json;
    # Shed is empty, AP >= 1 — bazaar inactive due to no items
    my ($bazaar) = grep { $_->{id} eq 'bazaar' } @{ $json->{primary_tabs} };
    ok !$bazaar->{active}, 'bazaar inactive when shed empty';
    is $bazaar->{reason}, 'No artifacts in shed', 'correct reason';
};

subtest 'prospecting — bazaar inactive' => sub {
    my $t = setup_prospecting;
    $t->get_ok('/nav')
      ->status_is(200)
      ->json_is('/current_view', 'prospecting')
      ->json_has('/context');

    my $json = $t->tx->res->json;
    my ($bazaar) = grep { $_->{id} eq 'bazaar' } @{ $json->{primary_tabs} };
    ok !$bazaar->{active}, 'bazaar inactive during prospecting';
    is $bazaar->{reason}, 'Finish your current expedition first', 'correct reason';
    is $json->{secondary_view}, 'factions', 'secondary is factions during prospecting';
};

subtest 'market visit — prospect inactive' => sub {
    my $t = setup_market;
    $t->get_ok('/nav')
      ->status_is(200)
      ->json_is('/current_view', 'market')
      ->json_has('/context');

    my $json = $t->tx->res->json;
    my ($prospect) = grep { $_->{id} eq 'prospect' } @{ $json->{primary_tabs} };
    ok !$prospect->{active}, 'prospect inactive during market';
    is $prospect->{reason}, 'Complete your market visit first', 'correct reason';
    is $json->{secondary_view}, 'shed', 'secondary is shed during market';
};

subtest 'market visit with banned stock — pawn tab inactive' => sub {
    my $t = setup_market_with_banned;
    $t->post_ok('/market/begin' => { 'X-CSRF-Token' => _csrf($t) })->status_is(200);

    $t->get_ok('/nav')->status_is(200);
    my $json = $t->tx->res->json;
    my ($pawn) = grep { $_->{id} eq 'pawn' } @{ $json->{primary_tabs} };
    ok !$pawn->{active}, 'pawn inactive while a market visit is in flight';
    is $pawn->{reason}, 'Finish your current market visit first', 'correct reason';

    # Requesting the pawn view must not resolve to it while blocked.
    $t->get_ok('/nav' => { 'X-Nav-View' => 'pawn' })->status_is(200);
    is $t->tx->res->json->{current_view}, 'market',
        'X-Nav-View pawn falls back to market while blocked';
};

subtest 'idle with banned stock — pawn tab active' => sub {
    my $t = setup_market_with_banned;
    # No market visit started: pawn must remain available (guard against
    # over-disabling).
    $t->get_ok('/nav')->status_is(200);
    my $json = $t->tx->res->json;
    my ($pawn) = grep { $_->{id} eq 'pawn' } @{ $json->{primary_tabs} };
    ok $pawn->{active}, 'pawn active in idle with banned stock and AP';
};

subtest 'prospecting context text' => sub {
    my $t = setup_prospecting;
    $t->get_ok('/nav')
      ->status_is(200);

    my $json = $t->tx->res->json;
    like $json->{context}, qr/INSTABILITY/, 'context contains instability';
    like $json->{context}, qr/STAGE/, 'context contains stage';
    like $json->{context}, qr/VALUE/, 'context contains value';
};

subtest 'market context text' => sub {
    my $t = setup_market;
    $t->get_ok('/nav')
      ->status_is(200);

    my $json = $t->tx->res->json;
    like $json->{context}, qr/BUYER/, 'context contains buyer';
    like $json->{context}, qr/IRRITATION/, 'context contains irritation';
    like $json->{context}, qr/MOOD/, 'context contains mood';
};

subtest 'idle context text' => sub {
    my $t = setup_idle;
    $t->get_ok('/nav')
      ->status_is(200);

    my $json = $t->tx->res->json;
    ok defined $json->{context}, 'context is defined';
};

subtest 'AP=1 — bazaar active but prospect inactive' => sub {
    my ($t) = TestWorld->create(
        username => 'lowap',
        char     => { ap => 1, ap_max => 15, onboarding => 15 },
        shed     => [ { %COG } ],
    );

    $t->get_ok('/nav')
      ->status_is(200);

    my $json = $t->tx->res->json;
    my ($prospect) = grep { $_->{id} eq 'prospect' } @{ $json->{primary_tabs} };
    ok !$prospect->{active}, 'prospect inactive when AP=1 (needs 2)';
    is $prospect->{reason}, 'Not enough AP (2 required)', 'correct reason for prospect';

    my ($bazaar) = grep { $_->{id} eq 'bazaar' } @{ $json->{primary_tabs} };
    ok $bazaar->{active}, 'bazaar active when AP=1';
};

subtest 'X-Nav-View header changes stored view' => sub {
    my $t = setup_idle;

    $t->get_ok('/nav' => {'X-Nav-View' => 'skills'})
      ->status_is(200)
      ->json_is('/current_view', 'skills');

    $t->get_ok('/nav')
      ->status_is(200)
      ->json_is('/current_view', 'skills', 'stored view persists');
};

subtest 'no activity defaults stored view to home' => sub {
    my ($t) = TestWorld->create(
        username => 'fresh',
        char     => { ap => 15, ap_max => 15, onboarding => 15 },
        # No current_view set — should default to home
    );

    $t->get_ok('/nav')
      ->status_is(200)
      ->json_is('/current_view', 'home', 'no stored view falls back to home');
};

subtest 'market context text when no active activity returns empty' => sub {
    my $t = setup_idle;
    $t->get_ok('/nav')
      ->status_is(200);

    my $json = $t->tx->res->json;
    # idle state, current_view is home — context should be defined
    ok defined($json->{context}), 'context is defined in idle';
};

subtest 'secondary_tabs include factions, account, orientation, mute' => sub {
    my $t = setup_idle;
    $t->get_ok('/nav')
      ->status_is(200);

    my $json = $t->tx->res->json;
    ok $json->{secondary_tabs}, 'secondary_tabs present';
    is scalar @{ $json->{secondary_tabs} }, 4, 'four secondary tabs with factions';

    my ($factions) = grep { $_->{id} eq 'factions' } @{ $json->{secondary_tabs} };
    ok $factions, 'factions tab present';
    is $factions->{type}, 'nav', 'factions is nav type';

    my ($account) = grep { $_->{id} eq 'account' } @{ $json->{secondary_tabs} };
    ok $account, 'account tab present';
    is $account->{type}, 'nav', 'account is nav type';
    is $account->{target}, 'secondary-content', 'account targets secondary-content';

    my ($orientation) = grep { $_->{id} eq 'orientation' } @{ $json->{secondary_tabs} };
    ok $orientation, 'orientation tab present';
    is $orientation->{type}, 'action', 'orientation is action type';

    my ($mute) = grep { $_->{id} eq 'mute' } @{ $json->{secondary_tabs} };
    ok $mute, 'mute tab present';
    is $mute->{type}, 'toggle', 'mute is toggle type';
    ok exists $mute->{toggle_state}, 'mute has toggle_state';
    ok exists $mute->{key}, 'mute has key field for POST body';
    is $mute->{key}, 'mute', 'mute key matches backend toggle handler';
};

subtest 'primary_tabs do not include account' => sub {
    my $t = setup_idle;
    $t->get_ok('/nav')
      ->status_is(200);

    my $json = $t->tx->res->json;
    my ($account) = grep { $_->{id} eq 'account' } @{ $json->{primary_tabs} };
    ok !$account, 'account not in primary_tabs';
};

subtest 'onboarding — fresh character hides unrevealed tabs' => sub {
    my ($t) = TestWorld->create(
        username => 'fresh',
        char     => { ap => 15, ap_max => 15, onboarding => 0 },
    );

    $t->get_ok('/nav')
      ->status_is(200);

    my $json = $t->tx->res->json;
    my @present = map { $_->{id} } @{ $json->{primary_tabs} };
    ok !grep({ $_ eq 'bazaar' } @present), 'bazaar hidden for fresh character'
        or diag explain $json->{primary_tabs};
    ok !grep({ $_ eq 'pvp' } @present), 'pvp hidden for fresh character'
        or diag explain $json->{primary_tabs};
    ok !grep({ $_ eq 'skills' } @present), 'skills hidden for fresh character'
        or diag explain $json->{primary_tabs};
    ok grep({ $_ eq 'home' } @present), 'home present for fresh character';
    ok grep({ $_ eq 'prospect' } @present), 'prospect present for fresh character';

    my @secondary = map { $_->{id} } @{ $json->{secondary_tabs} };
    ok !grep({ $_ eq 'factions' } @secondary), 'factions hidden for fresh character';
    ok grep({ $_ eq 'account' } @secondary), 'account present for fresh character';
};

subtest 'onboarding — bazaar revealed with shed item' => sub {
    my ($t) = TestWorld->create(
        username => 'shedder',
        char     => { ap => 15, ap_max => 15, onboarding => 1 },  # BIT_BAZAAR only
        shed     => [ { %COG } ],
    );

    $t->get_ok('/nav')
      ->status_is(200);

    my $json = $t->tx->res->json;
    my @present = map { $_->{id} } @{ $json->{primary_tabs} };
    ok grep({ $_ eq 'bazaar' } @present), 'bazaar present for shedder';
    ok !grep({ $_ eq 'skills' } @present), 'skills still hidden';
    ok !grep({ $_ eq 'pvp' } @present), 'pvp still hidden';
};

subtest 'toggle mute flips settings_muted' => sub {
    my $t = setup_idle;
    my $csrf = _csrf($t);

    my $json = $t->tx->res->json;
    my ($mute_before) = grep { $_->{id} eq 'mute' } @{ $json->{secondary_tabs} };
    my $before = $mute_before->{toggle_state};

    $t->post_ok('/nav/toggle' => {'X-CSRF-Token' => $csrf} => json => { key => 'mute' })
      ->status_is(200);

    my $after_json = $t->tx->res->json;
    my ($mute_after) = grep { $_->{id} eq 'mute' } @{ $after_json->{secondary_tabs} };
    is $mute_after->{toggle_state}, $before ? 0 : 1, 'toggle_state flipped';
};

done_testing();