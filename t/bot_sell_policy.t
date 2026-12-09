use Modern::Perl;
use Test2::V0;
use FindBin;
use lib ("$FindBin::Bin/../lib");
use MagicMountain::Bot::SellPolicy;

subtest 'should_stand_pat with stand_pat_resolve => [high]' => sub {
    my $policy = {
        name   => 'value_loyalist',
        params => { stand_pat_resolve => [qw(high)] },
    };
    ok  MagicMountain::Bot::SellPolicy::should_stand_pat('high',   $policy), 'high resolve accepted';
    ok !MagicMountain::Bot::SellPolicy::should_stand_pat('medium', $policy), 'medium resolve rejected';
    ok !MagicMountain::Bot::SellPolicy::should_stand_pat('low',    $policy), 'low resolve rejected';
};

subtest 'should_stand_pat with stand_pat_resolve => [high, medium]' => sub {
    my $policy = {
        name   => 'value_loyalist',
        params => { stand_pat_resolve => [qw(high medium)] },
    };
    ok  MagicMountain::Bot::SellPolicy::should_stand_pat('high',   $policy), 'high resolve accepted';
    ok  MagicMountain::Bot::SellPolicy::should_stand_pat('medium', $policy), 'medium resolve accepted';
    ok !MagicMountain::Bot::SellPolicy::should_stand_pat('low',    $policy), 'low resolve rejected';
};

subtest 'should_stand_pat default profile (no stand_pat_resolve)' => sub {
    my $policy = {
        name   => 'default',
        params => {},
    };
    ok !MagicMountain::Bot::SellPolicy::should_stand_pat('high',   $policy), 'high resolve default false';
    ok !MagicMountain::Bot::SellPolicy::should_stand_pat('medium', $policy), 'medium resolve default false';
    ok !MagicMountain::Bot::SellPolicy::should_stand_pat('low',    $policy), 'low resolve default false';
};

subtest 'accept_customer with faction_loyalist matches on faction_id' => sub {
    # Customer hashes come from Customer::TO_JSON — they carry faction_id,
    # never a bare 'faction' key (P1.4: the policy compared $cust->{faction},
    # which never exists, so loyalists rejected every customer).
    my $policy = {
        name   => 'faction_loyalist',
        params => { faction => 'syndicate' },
    };

    my $match = { faction_id => 'syndicate', faction_name => 'Syndicate' };
    ok MagicMountain::Bot::SellPolicy::accept_customer($match, $policy),
        'same-faction customer accepted';

    my $mismatch = { faction_id => 'faculty', faction_name => 'Faculty' };
    ok !MagicMountain::Bot::SellPolicy::accept_customer($mismatch, $policy),
        'other-faction customer rejected';

    my $no_faction = { faction_name => 'Nobody' };
    ok !MagicMountain::Bot::SellPolicy::accept_customer($no_faction, $policy),
        'customer without faction_id rejected';
};

subtest 'accept_customer default policy accepts everyone' => sub {
    my $policy = { name => 'default', params => {} };
    ok MagicMountain::Bot::SellPolicy::accept_customer(
        { faction_id => 'syndicate' }, $policy), 'default accepts any customer';
};

done_testing;
