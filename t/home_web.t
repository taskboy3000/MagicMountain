use Modern::Perl;
use Test::More;

use FindBin;
use lib ("$FindBin::Bin/../lib", "$FindBin::Bin/lib");
use TestWorld;

# Standard fixture: player with skill_prospecting 1, AP 15, plus one
# test_cog shed item (the shed_available advisory needs stock).
sub world {
    my (%opts) = @_;
    return TestWorld->create(
        char => { ap => 15, ap_max => 15, cols => { skill_prospecting => 1 } },
        shed => [ {
            artifact_id => 'test_cog',
            original_value => 10, decayed_value => 10,
            estimated_value_min => 8, estimated_value_max => 12,
        } ],
        %opts,
    );
}

subtest 'JSON — shed + AP available shows suggestions' => sub {
    my ($t) = world();

    $t->get_ok('/home')
      ->status_is(200)
      ->json_is('/ok' => 1)
      ->json_has('/suggestions');

    my $suggestions = $t->tx->res->json->{suggestions};
    my @texts = map { $_->{text} } @$suggestions;

    ok grep(/Shed inventory detected/, @texts), 'shed_available advisory present';
    ok grep(/Mountain intake/, @texts), 'ap_available advisory present';
};

subtest 'JSON — no shed + no AP shows idle suggestion' => sub {
    my ($t) = TestWorld->create(
        username => 'tired',
        char     => { ap => 0, ap_max => 15 },
    );

    $t->get_ok('/home')
      ->status_is(200)
      ->json_is('/ok' => 1)
      ->json_has('/suggestions');

    my $suggestions = $t->tx->res->json->{suggestions};
    my @texts = map { $_->{text} } @$suggestions;

    ok grep(/No salvage logged/, @texts), 'idle advisory present';
};

subtest 'JSON — shed + no AP shows no_ap_with_shed suggestion' => sub {
    my ($t) = TestWorld->create(
        username   => 'stocked',
        char       => { ap => 0, ap_max => 15 },
        shed       => [ {
            artifact_id => 'test_cog',
            original_value => 10, decayed_value => 10,
            estimated_value_min => 8, estimated_value_max => 12,
        } ],
    );

    $t->get_ok('/home')
      ->status_is(200)
      ->json_is('/ok' => 1)
      ->json_has('/suggestions');

    my $suggestions = $t->tx->res->json->{suggestions};
    my @texts = map { $_->{text} } @$suggestions;

    ok grep(/in storage awaiting/, @texts), 'no_ap_with_shed advisory present';
};

subtest 'JSON — season end shows season_end suggestion' => sub {
    my ($t) = TestWorld->create(
        username   => 'closer',
        season     => { day => 28 },
        char       => { ap => 15, ap_max => 15 },
        shed       => [ {
            artifact_id => 'test_cog',
            original_value => 10, decayed_value => 10,
            estimated_value_min => 8, estimated_value_max => 12,
        } ],
    );

    $t->get_ok('/home')
      ->status_is(200)
      ->json_is('/ok' => 1)
      ->json_has('/suggestions');

    my $suggestions = $t->tx->res->json->{suggestions};
    my @texts = map { $_->{text} } @$suggestions;

    ok grep(/Season terminal/, @texts), 'season_end advisory present';
};

subtest 'JSON — faction hunger suggestion appears when days_since_purchase >= 3' => sub {
    my ($t) = TestWorld->create(
        username   => 'hungry_faction',
        season     => {
            day => 10,
            faction_state => {
                syndicate => { name => 'Syndicate', days_since_purchase => 4 },
            },
        },
        char       => { ap => 15, ap_max => 15 },
        shed       => [ {
            artifact_id => 'test_cog',
            original_value => 10, decayed_value => 10,
            estimated_value_min => 8, estimated_value_max => 12,
        } ],
    );

    $t->get_ok('/home')
      ->status_is(200)
      ->json_is('/ok' => 1);

    my $suggestions = $t->tx->res->json->{suggestions};
    my @texts = map { $_->{text} } @$suggestions;

    # Should have shed_available, ap_available, AND faction_hunger
    ok grep(/Syndicate/, @texts), 'faction hunger advisory references Syndicate';
};

subtest 'fragment — renders dashboard with advisory text' => sub {
    my ($t) = world();

    $t->get_ok('/home?_format=fragment')
      ->status_is(200)
      ->content_like(qr/Shed inventory detected/, 'fragment contains shed_available advisory')
      ->content_like(qr/Mountain intake/, 'fragment contains ap_available advisory')
      ->content_like(qr/OFFER/, 'fragment contains offer suggestion icon')
      ->content_like(qr/DRILL/, 'fragment contains drill suggestion icon')
      ->content_like(qr/thermal/, 'fragment shed row shows trait tags');
};

subtest 'fragment — climate premium badge in salvage ledger' => sub {
    my ($t) = TestWorld->create(
        char   => { ap => 15, ap_max => 15, cols => { skill_prospecting => 1 } },
        season => {
            faction_climate => {
                dominant_faction_name => 'TestFaction',
                intensity_label => 'Mild',
                intensity => 1,
                market => {
                    buyer_trait_biases => { thermal => 1, volatile => 1 },
                    market_summary => 'Testing',
                },
                town_crier => { hint => 'test' },
                finds_summary => 'Strong boost: thermal, volatile.',
            },
        },
        shed   => [ {
            artifact_id => 'test_cog',
            original_value => 10, decayed_value => 10,
            behaviors  => ['thermal'],
            estimated_value_min => 8, estimated_value_max => 12,
        } ],
    );
    $t->get_ok('/home?_format=fragment')->status_is(200);
    my $html = $t->tx->res->body;
    like($html, qr/mm-text-amber/, 'home shed premium badge class present');
    like($html, qr/title="premium"/, 'home shed premium badge title present');
    like($html, qr/Strong boost: thermal/, 'finds summary rendered');
};

subtest 'fragment — tags gated when skill_prospecting=0' => sub {
    my ($t) = TestWorld->create(
        username => 'rookie',
        char     => { ap => 15, ap_max => 15, cols => { skill_prospecting => 0 } },
        shed     => [ {
            artifact_id => 'test_cog',
            original_value => 10, decayed_value => 10,
            behaviors  => ['thermal'],
            estimated_value_min => 8, estimated_value_max => 12,
        } ],
    );
    $t->get_ok('/home?_format=fragment')->status_is(200);
    my $html = $t->tx->res->body;
    like($html, qr/\b-\b/, 'gated tags show dash placeholder');
    unlike($html, qr/thermal/, 'trait names not visible when gated');
};

subtest 'fragment — climate card PROSPECT REPORT visible when skill_prospecting=0' => sub {
    my ($t) = TestWorld->create(
        username => 'rookie2',
        char     => { ap => 15, ap_max => 15, cols => { skill_prospecting => 0 } },
        season   => {
            faction_climate => {
                dominant_faction_name => 'Syndicate',
                intensity_label => 'Mild', intensity => 1,
                market => { buyer_trait_biases => { volatile => 1 }, market_summary => 'Test' },
                town_crier => { hint => 'test' },
                finds_summary => 'Strong boost: thermal, storage.',
            },
        },
    );
    $t->get_ok('/home?_format=fragment')->status_is(200);
    my $html = $t->tx->res->body;
    like($html, qr/PROSPECT REPORT:/, 'climate card shows PROSPECT REPORT heading');
    like($html, qr/Strong boost: thermal/,
        'climate card shows finds summary');
};

subtest 'fragment — finds fallback when finds_summary missing' => sub {
    my ($t) = TestWorld->create(
        username => 'rookie3',
        char     => { ap => 15, ap_max => 15, cols => { skill_prospecting => 0 } },
        season   => {
            faction_climate => {
                dominant_faction_name => 'Syndicate',
                intensity_label => 'Mild', intensity => 1,
                market => { buyer_trait_biases => { volatile => 1 }, market_summary => 'Test' },
                town_crier => { hint => 'test' },
                # no finds_summary — simulates pre-existing data after deploy
            },
        },
    );
    $t->get_ok('/home?_format=fragment')->status_is(200);
    my $html = $t->tx->res->body;
    like($html, qr/Climate recalibrating/,
        'fallback text shown when finds_summary is absent');
};

subtest 'fragment — BAZAAR REPORT still renders narrative crier text' => sub {
    my ($t) = TestWorld->create(
        username => 'rookie4',
        char     => { ap => 15, ap_max => 15, cols => { skill_prospecting => 0 } },
        season   => {
            crier_message => 'Roads Belong to Fast Money — Expect rush traffic.',
            faction_climate => {
                dominant_faction_name => 'Syndicate',
                intensity_label => 'Mild', intensity => 1,
                market => { buyer_trait_biases => { volatile => 1 }, market_summary => 'Test' },
                town_crier => { hint => 'test' },
                finds_summary => 'Strong boost: thermal.',
            },
        },
    );
    $t->get_ok('/home?_format=fragment')->status_is(200);
    my $html = $t->tx->res->body;
    like($html, qr/Roads Belong to Fast Money/,
        'BAZAAR REPORT section renders crier text');
    like($html, qr/Strong boost: thermal/,
        'Finds line shows distinct data-driven text');
};

done_testing;