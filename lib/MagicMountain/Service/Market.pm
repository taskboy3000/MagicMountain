package MagicMountain::Service::Market;
use Mojo::Base '-base', '-signatures';

# ── The bazaar economy, in one place ────────────────────────────────
# Every market rule lives here: who shows up (faction pick, customer
# build), what they will pay (multipliers, counters, stand-pat), and
# what a sale does to the world (settle_sale). Activity::MarketVisit
# is the dispatcher: phases, AP, persistence, and transcript writes
# stay there; this service computes and returns, it never persists.
#
# The service reads the app for config, season, dominance/pvp state,
# and flavor content, but it owns no character or season writes —
# callers apply the returned deltas through the model APIs.

has app      => sub { die "app is required" };

# The faction definitions the activity loaded from its content file.
# Passed in explicitly (not read from the app) so the service tests
# against the same faction data the activity was constructed with.
has factions => sub { die "factions is required" };

# ── Faction selection ────────────────────────────────────────────────

sub weighted_faction ($self, $char) {
    my $factions = $self->factions;
    if (!$self->app->config->{market_faction_loyalty}) {
        return $factions->[int(rand(scalar @$factions))];
    }
    my $standing = $char->getCol('standing') // {};
    my $snubs    = $char->getCol('faction_snubs') // {};

    my $total = 0;
    my @weights;
    for my $f (@$factions) {
        my $eff_standing = $standing->{$f->{id}} // 0;
        $eff_standing = 10 if $eff_standing > 10;
        my $w = 1.0 + ($eff_standing * 0.25);
        $w -= ($snubs->{$f->{id}} // 0) * 0.25;
        $w = 0.2 if $w < 0.2;
        push @weights, { faction => $f, weight => $w };
        $total += $w;
    }

    my $roll = rand($total);
    my $cumulative = 0;
    for my $entry (@weights) {
        $cumulative += $entry->{weight};
        return $entry->{faction} if $roll < $cumulative;
    }
    return $factions->[0];
}

sub faction_by_id ($self, $faction_id) {
    for my $f (@{ $self->factions }) {
        return $f if $f->{id} eq $faction_id;
    }
    return;
}

sub pick_behaviors ($self, $faction, $climate_biases = undef) {
    my $interests = $faction->{interests} // [];
    my $count = 1 + int(rand(scalar @$interests > 1 ? 3 : 1));
    my @pool;
    if ($climate_biases && keys %$climate_biases) {
        my %seen;
        for my $t (sort keys %$climate_biases) { $seen{$t} = 1; push @pool, $t; }
        for my $t (@$interests) { push @pool, $t unless $seen{$t}++; }
    } else {
        @pool = @$interests;
    }
    $count = scalar @pool if $count > scalar @pool;
    my @picked;
    for (1 .. $count) {
        last unless @pool;
        my $idx = int(rand(scalar @pool));
        push @picked, splice(@pool, $idx, 1);
    }
    return \@picked;
}

# ── Customer build ───────────────────────────────────────────────────
# The customer struct is the negotiation's working state: budget,
# patience, desires. Climate (dominance) effects and rival-pressure
# effects are consumed by the caller and passed in as plain numbers;
# this method is the rule that turns them into a customer.

sub build_customer ($self, %params) {
    my $faction        = $params{faction}        or die "faction is required";
    my $char           = $params{char}           or die "char is required";
    my $climate_biases = $params{climate_biases} // {};
    my $portrait_id    = $params{portrait_id};

    my $standing       = $char->getCol('standing') // {};
    my $faction_sales  = $char->getCol('faction_sales') // {};
    my $sell           = $char->getCol('skill_selling') // 0;

    my $mult_bonus     = ($standing->{$faction->{id}} // 0) * 0.05;
    # RNG-order contract: the caller draws the base budget BEFORE the
    # portrait (seeded tests depend on it). Pass the rolled value in;
    # direct service callers get the roll here.
    my $soft_budget    = $self->base_budget($standing->{$faction->{id}} // 0,
                                            $params{base_budget})
        + ($params{budget_delta} // 0);
    my $sales_to_faction = ($faction_sales->{$faction->{id}} // 0);

    my $customer = {
        faction_id          => $faction->{id},
        faction_name        => $faction->{name},
        disposition         => $faction->{disposition},
        portrait_id         => $portrait_id,
        desired_behaviors   => $self->pick_behaviors($faction, $climate_biases),
        base_multiplier     => ($faction->{base_multiplier} // 1.0) + $mult_bonus,
        offer_value         => undef,
        irritation          => int(rand(4)),
        irritation_threshold => 4,
        settle_chance       => $faction->{settle_chance} // 0.15,
        soft_budget         => $soft_budget,
        absolute_budget     => int($soft_budget * 1.2),
        spent_so_far        => 0,
        loyalty_free_mismatches => $sales_to_faction >= 1 ? 1 : 0,
        (keys %$climate_biases ? (climate_trait_biases => $climate_biases) : ()),
    };

    # ── Faction climate: patience delta for the dominant faction ────
    if (keys %$climate_biases) {
        if ($customer->{faction_id} eq ($params{dominant_faction_id} // '')) {
            $customer->{irritation_threshold} += ($params{patience_delta} // 0);
        }
    }
    # ── Faction climate: mood delta (market-wide) ───────────────────
    my $mood_delta = $params{mood_delta} // 0;
    if ($mood_delta) {
        $customer->{irritation} -= $mood_delta;
        $customer->{irritation} = 0 if $customer->{irritation} < 0;
    }

    # ── Rival Pressure: effects consumed on visit begin ─────────────
    my $irritation_floor = $params{irritation_floor};
    $customer->{irritation} = $irritation_floor
        if defined $irritation_floor;
    my $budget_ratio = $params{budget_ratio} // 1.0;
    $customer->{absolute_budget} = int($customer->{absolute_budget} * $budget_ratio)
        if $budget_ratio != 1.0;

    return $customer;
}

# Base purse before standing bonus and climate effects: 30 + rand(30).
# The roll is exposed separately because the RNG-order contract (seeded
# tests) requires Activity::begin to draw the budget BEFORE the portrait.
sub roll_base_budget ($self) {
    return 30 + int(rand(30));
}

sub base_budget ($self, $standing_pct, $rolled = undef) {
    return ($rolled // $self->roll_base_budget) + ($standing_pct // 0) * 5;
}

# ── Valuation ────────────────────────────────────────────────────────

sub dynamic_multiplier ($self, $season, $faction_id, $behaviors, $saturation_floor = undef) {
    my $faction = $self->faction_by_id($faction_id) or return 1.0;
    my $fs      = $season->getCol('faction_state') // {};
    my $fdata   = $fs->{$faction_id};

    my $mult = $faction->{base_multiplier} // 1.0;
    return $mult unless $fdata;

    my $intake       = $fdata->{intake_by_trait} // {};
    my $sat_rate     = $self->app->config->{market_trait_saturation_rate} // 0.02;
    my $max_discount = $self->app->config->{market_max_saturation_discount} // 0.50;
    my $total_discount = 0;
    for my $trait (@$behaviors) {
        $total_discount += $sat_rate * ($intake->{$trait} // 0);
    }
    $total_discount = $max_discount if $total_discount > $max_discount;
    my $sat_factor = 1 - $total_discount;
    # Pressure saturation floor: one-way clamp downward (Corner the Market).
    # If set, the saturation factor is reduced to the floor, never raised.
    $sat_factor = $saturation_floor
        if defined $saturation_floor && $sat_factor > $saturation_floor;
    $mult *= $sat_factor;

    if ($self->app->can('dominance_service') && (my $dseason = $self->app->active_season)) {
        my $dom = $self->app->dominance_service;
        if ($dom->saturation_floor_active($dseason, $faction_id, $behaviors->[0] // '')) {
            $mult = $faction->{base_multiplier} if $mult < $faction->{base_multiplier};
        }
    }

    my $daily_intake  = $fdata->{daily_intake} // 0;
    my $appetite_base = $faction->{daily_appetite_base} // 3;
    if ($self->app->can('dominance_service') && (my $aseason = $self->app->active_season)) {
        $appetite_base += $self->app->dominance_service->appetite_delta($aseason);
    }
    $appetite_base = 1 if $appetite_base < 1;
    if ($daily_intake >= $appetite_base) {
        $mult *= ($self->app->config->{market_post_appetite_penalty} // 0.50);
    }

    my $days_idle        = $fdata->{days_since_purchase} // 0;
    my $desperation_days = $faction->{desperation_days} // 3;
    if ($days_idle >= $desperation_days) {
        $mult *= ($self->app->config->{market_desperation_bonus} // 1.30);
    }

    return $mult;
}

# 3+ sales to a faction earn a 5% loyalty premium.
sub loyalty_bonus ($self, $char, $faction_id, $offer_value) {
    my $sales = $char->getCol('faction_sales') // {};
    return ($sales->{$faction_id} // 0) >= 3
        ? int($offer_value * 1.05)
        : $offer_value;
}

# Match premium: selling skill 3+ haggles harder (1.4x vs 1.2x), and
# climate trait biases stack on top. Returns (multiplier, premium_pct)
# where premium_pct is the climate-only share, for the view model.
sub match_pricing ($self, $sell, $climate_biases, $behaviors) {
    my $match_mult = $sell >= 3 ? 1.4 : 1.2;
    my $base_match = $match_mult;
    if ($climate_biases && keys %$climate_biases) {
        for my $b (@{ $behaviors // [] }) {
            $match_mult *= (1 + ($climate_biases->{$b} // 0));
        }
    }
    my $premium_pct = $match_mult > $base_match
        ? int(($match_mult / $base_match - 1) * 100 + 0.5) : 0;
    return ($match_mult, $premium_pct);
}

# A non-match still settles sometimes, at half value.
sub settle_value ($self, $decayed, $dyn_mult) {
    return int($decayed * $dyn_mult * 0.5);
}

# Counter-offer pricing: selling skill and faction standing improve the
# fraction of the dynamic price offered; the customer's remaining budget
# caps it; the settle price is the floor.
sub counter_pricing ($self, %params) {
    my $decayed      = $params{decayed}      // 0;
    my $dyn_mult     = $params{dyn_mult}     // 1.0;
    my $sell         = $params{sell}         // 0;
    my $standing_pct = $params{standing_pct} // 0;
    my $remaining    = $params{remaining};

    my $counter_pct = 0.75;
    $counter_pct = 0.80 if $sell >= 2;
    $counter_pct += $standing_pct * 0.01;
    $counter_pct = 0.95 if $counter_pct > 0.95;

    my $value = int($decayed * $dyn_mult * $counter_pct);

    # Cap at the customer's remaining budget.
    my $was_capped = defined $remaining && $value > $remaining;
    $value = $remaining if $was_capped;

    # Floor: never below the settle price (50%).
    my $settle_floor = int($decayed * $dyn_mult * 0.50);
    $value = $settle_floor if $value < $settle_floor;

    return { value => $value, was_capped => $was_capped ? 1 : 0 };
}

# Stand-pat: demand the full dynamic price.
sub stand_price ($self, $decayed, $dyn_mult) {
    return int($decayed * $dyn_mult);
}

sub stand_pat_chance ($self, $char, $customer) {
    my $sell     = $char->getCol('skill_selling') // 0;
    my $standing = $char->getCol('standing') // {};
    my $std_pct  = $standing->{$customer->{faction_id}} // 0;
    my $chance   = 0.30 + ($sell * 0.15) + ($std_pct * 0.02);
    $chance = 0.85 if $chance > 0.85;
    return $chance;
}

# The patience price of a refused mismatch: selling skill 2+ keeps the
# customer from taking offense.
sub mismatch_irritation_gain ($self, $sell) {
    return $sell >= 2 ? 0 : 1;
}

sub resolve_bucket ($self, $chance) {
    my $eps = 1e-10;
    return 'high'   if $chance >= 0.65 - $eps;
    return 'medium' if $chance >= 0.45 - $eps;
    return 'low';
}

# The dominant faction's banned traits are refused outright at the stall.
sub banned_trait_match ($self, $season, $behaviors) {
    return unless $season;
    my $climate = $season->getCol('faction_climate') // {};
    my @banned = @{ $climate->{banned_traits} // [] };
    return unless @banned;
    my $item_behaviors = $behaviors // [];
    for my $bt (@banned) {
        return $bt if grep { $_ eq $bt } @$item_behaviors;
    }
    return;
}

# ── Budget pressure ──────────────────────────────────────────────────

sub budget_pressure_state ($self, $customer) {
    my $budget = $customer->{soft_budget} or return { state => 'mood_comfortable', display => 'COMFORTABLE', pct => 0 };
    my $pct = ($customer->{spent_so_far} // 0) / $budget;
    my ($state, $display);
    if    ($pct <= 0.50) { $state = 'mood_comfortable'; $display = 'COMFORTABLE' }
    elsif ($pct <= 0.80) { $state = 'mood_interested';  $display = 'INTERESTED' }
    elsif ($pct <= 1.00) { $state = 'mood_wary';        $display = 'WARY' }
    elsif ($pct <= 1.10) { $state = 'mood_strained';    $display = 'STRAINED' }
    elsif ($pct <  1.20) { $state = 'mood_leaving';     $display = 'STRAINED' }
    else                 { $state = 'mood_over_absolute'; $display = 'OVER LIMIT' }
    return { state => $state, display => $display, pct => $pct };
}

# ── View-model rules ─────────────────────────────────────────────────
# Read-side presentation rules that used to live in Controller::Market.
# The controller decides transport (fragment vs JSON) and computes URLs;
# these rules decide what the customer looks like.

# Irritation → portrait mood. The customer build carries irritation as a
# plain integer (0..10 range via effects); the portrait SVGs come in
# happy/neutral/mad variants.
sub portrait_mood ($self, $customer) {
    my $irritation = $customer->{irritation} // 0;
    return $irritation <= 1 ? 'happy'
         : $irritation <= 3 ? 'neutral'
         : 'mad';
}

# Resolve a faction's icon URL from the faction definitions. The image
# base URL is pre-computed by the caller (services never call url_for).
sub faction_icon_url ($self, $factions, $faction_id, $image_base) {
    return unless $faction_id;
    for my $f (@{ $factions // [] }) {
        next unless ($f->{id} // '') eq $faction_id;
        return $f->{icon} ? $image_base . '/' . $f->{icon} : undef;
    }
    return;
}

# Budget reveal: experienced sellers (skill_selling >= 3) see the
# customer's budget window before offering. Returns the extra view keys
# (empty hash when the reveal does not apply) so the controller can
# splice them into the customer view.
sub budget_reveal ($self, $customer, $sell) {
    return () unless ($sell // 0) >= 3;
    return (
        budget_min => $customer->{soft_budget},
        budget_max => $customer->{absolute_budget},
    );
}

# ── Sale settlement ──────────────────────────────────────────────────
# The single settlement brain. Both former sale paths (maxed-out and
# normal) ran duplicate scrap/score/standing/faction-state blocks; this
# method computes every consequence of one sale in one place. It returns
# plain deltas — the activity applies them through model APIs and owns
# all persistence and transcript writes.
#
# Returns:
#   outcome        => 'over_budget' | 'maxed_out' | 'sold'
#   over_budget:   irritation_gain (2)
#   maxed_out:     bonus (20% of value), total (spent so far incl. this sale)
#   sold:          bonus (precision, 15% within 5% of absolute budget),
#                  over_soft, irritation_gain (1 when over soft budget),
#                  total (value + bonus), pressure (budget_pressure_state)
#   all outcomes except over_budget:
#                  spent_so_far, value_awarded, standing_delta,
#                  faction_state (post-sale delta for season[fid])
sub settle_sale ($self, %params) {
    my $customer    = $params{customer}    or die "customer is required";
    my $value       = $params{value}       // 0;
    my $sale_type   = $params{sale_type}   or die "sale_type is required";
    my $has_evolved = $params{has_evolved} // 0;
    my $behaviors   = $params{behaviors}   // [];
    my $sales_before = $params{sales_before} // 0;

    my $abs_budget  = $customer->{absolute_budget} // 999999;
    my $soft_budget = $customer->{soft_budget}     // 999999;
    my $spent_before = $customer->{spent_so_far}   // 0;
    my $new_spent    = $spent_before + $value;

    # ── Over the absolute budget: refused, patience cost ────────────
    if ($new_spent > $abs_budget) {
        return { outcome => 'over_budget', irritation_gain => 2 };
    }

    my $over_soft = $new_spent > $soft_budget;

    # ── Bonus: maxed-out beats precision (they are mutually exclusive) ─
    my $bonus = 0;
    my $maxed;
    if ($new_spent >= $abs_budget) {
        # Budget exhausted: maxed out this sale. Precision can't fire
        # because we're at >=100%, so bonus_base is the maxed rate.
        $maxed = 1;
        $bonus = int($value * 0.20);
    } else {
        my $pct_of_abs = $new_spent / ($abs_budget || 1);
        $bonus = int($value * 0.15)
            if $pct_of_abs >= 0.95 && $pct_of_abs < 1.0;
    }

    # ── Standing delta: sale quality + loyalty milestones ───────────
    my $total_to_faction = $sales_before + 1;
    my $delta;
    if ($sale_type eq 'match') {
        $delta = $over_soft ? 1 : 2;
    } else {
        $delta = ($sale_type eq 'counter' || $sale_type eq 'stand_pat') ? 1 : 0;
    }
    $delta++ if $has_evolved;
    $delta++ if $total_to_faction >= 2;
    $delta++ if $total_to_faction >= 4;

    # ── Faction state delta (applied by the caller with //= / +=) ───
    my %intake_add;
    $intake_add{$_}++ for @$behaviors;

    my $result = {
        outcome         => $maxed ? 'maxed_out' : 'sold',
        bonus           => $bonus,
        precision       => ($bonus && !$maxed) ? 1 : 0,
        over_soft       => $over_soft ? 1 : 0,
        irritation_gain => (!$maxed && $over_soft) ? 1 : 0,
        spent_so_far    => $new_spent,
        value_awarded   => $value + $bonus,
        standing_delta  => $delta,
        sales_after     => $total_to_faction,
        faction_state   => {
            influence_add       => $value + $bonus,
            artifacts_add       => 1,
            daily_intake_add    => 1,
            days_since_purchase => 0,
            intake_by_trait_add => \%intake_add,
        },
    };
    $result->{total} = $new_spent if $maxed;

    if (!$maxed) {
        $result->{pressure} = $self->budget_pressure_state({
            %$customer, spent_so_far => $new_spent,
        });
    }

    return $result;
}

1;