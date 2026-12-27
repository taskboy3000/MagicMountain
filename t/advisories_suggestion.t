use Modern::Perl;
use Test::More;

use FindBin;
use lib ("$FindBin::Bin/../lib", "$FindBin::Bin/lib");
use TestWorld;

# Standard shed item used by the banned-trait fixtures (behaviors vary).
sub cog {
    my (%over) = @_;
    return {
        artifact_id         => 'test_cog',
        original_value      => 10, decayed_value => 10,
        estimated_value_min => 8,  estimated_value_max => 12,
        %over,
    };
}

subtest 'climate_finds — appears when has_meaningful_finds and AP available' => sub {
    my ($t) = TestWorld->create(
        username => 'tester',
        char     => { ap => 15, ap_max => 15 },
        season   => {
            faction_climate => {
                dominant_faction_name => 'Syndicate', intensity_label => 'Strong',
                intensity => 1, finds_summary => 'Strong boost: thermal.',
                has_meaningful_finds => 1,
                market => { market_summary => 'Neutral' },
            },
        },
    );
    $t->get_ok('/home')->status_is(200);
    my $suggestions = $t->tx->res->json->{suggestions};
    my @texts = map { $_->{text} } @$suggestions;
    ok grep(/Mountain favoring/, @texts), 'climate_finds advisory present';
    ok grep(/Strong boost: thermal/, @texts), 'finds_summary data in text';
};

subtest 'climate_finds — absent when has_meaningful_finds is false' => sub {
    my ($t) = TestWorld->create(
        username => 'tester',
        char     => { ap => 15, ap_max => 15 },
        season   => {
            faction_climate => {
                dominant_faction_name => 'Syndicate', intensity_label => 'Contested',
                intensity => 0, finds_summary => 'No meaningful climate effect on prospecting today.',
                has_meaningful_finds => 0,
                market => { market_summary => 'Neutral' },
            },
        },
    );
    $t->get_ok('/home')->status_is(200);
    my $suggestions = $t->tx->res->json->{suggestions};
    my @texts = map { $_->{text} } @$suggestions;
    ok !grep(/Mountain favoring/, @texts), 'climate_finds absent when no meaningful finds';
};

subtest 'climate_finds — absent when AP insufficient' => sub {
    my ($t) = TestWorld->create(
        username => 'tester',
        char     => { ap => 0, ap_max => 15 },
        season   => {
            faction_climate => {
                dominant_faction_name => 'Syndicate', intensity_label => 'Strong',
                intensity => 1, finds_summary => 'Strong boost: thermal.',
                has_meaningful_finds => 1,
                market => { market_summary => 'Neutral' },
            },
        },
    );
    $t->get_ok('/home')->status_is(200);
    my $suggestions = $t->tx->res->json->{suggestions};
    my @texts = map { $_->{text} } @$suggestions;
    ok !grep(/Mountain favoring/, @texts), 'climate_finds absent when no AP';
};

subtest 'banned_trait — appears when shed items have banned behaviors' => sub {
    my ($t) = TestWorld->create(
        username => 'tester',
        char     => { ap => 15, ap_max => 15, scrap => 10 },
        shed     => [ cog( behaviors => ['thermal'] ) ],
        season   => {
            faction_climate => {
                dominant_faction_name => 'Syndicate', intensity_label => 'Strong',
                intensity => 1, banned_traits => ['thermal', 'storage'],
                market => { market_summary => 'Neutral' },
            },
        },
    );
    $t->get_ok('/home')->status_is(200);
    my $suggestions = $t->tx->res->json->{suggestions};
    my @texts = map { $_->{text} } @$suggestions;
    ok grep(/Restricted items in shed/, @texts), 'banned_trait advisory present';
    ok grep(/thermal/, @texts), 'banned trait name in advisory';
};

subtest 'banned_trait — absent when no banned traits match' => sub {
    my ($t) = TestWorld->create(
        username => 'tester',
        char     => { ap => 15, ap_max => 15, scrap => 10 },
        shed     => [ cog( behaviors => ['force'] ) ],
        season   => {
            faction_climate => {
                dominant_faction_name => 'Syndicate', intensity_label => 'Strong',
                intensity => 1, banned_traits => ['thermal'],
                market => { market_summary => 'Neutral' },
            },
        },
    );
    $t->get_ok('/home')->status_is(200);
    my $suggestions = $t->tx->res->json->{suggestions};
    my @texts = map { $_->{text} } @$suggestions;
    ok !grep(/Restricted items in shed/, @texts), 'banned_trait absent when no match';
};

subtest 'scrap_low — appears when scrap < 5' => sub {
    my ($t) = TestWorld->create(
        username => 'tester',
        char     => { ap => 15, ap_max => 15, scrap => 3 },
    );
    $t->get_ok('/home')->status_is(200);
    my $suggestions = $t->tx->res->json->{suggestions};
    my @texts = map { $_->{text} } @$suggestions;
    ok grep(/Scrap reserves low/, @texts), 'scrap_low advisory present';
};

subtest 'scrap_low — absent when scrap >= 5' => sub {
    my ($t) = TestWorld->create(
        username => 'tester',
        char     => { ap => 15, ap_max => 15, scrap => 5 },
    );
    $t->get_ok('/home')->status_is(200);
    my $suggestions = $t->tx->res->json->{suggestions};
    my @texts = map { $_->{text} } @$suggestions;
    ok !grep(/Scrap reserves low/, @texts), 'scrap_low absent at scrap >= 5';
};

done_testing;