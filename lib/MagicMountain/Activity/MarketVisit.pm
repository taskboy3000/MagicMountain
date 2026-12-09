package MagicMountain::Activity::MarketVisit;
use Modern::Perl;
use Mojo::Base 'MagicMountain::Activity', '-signatures';

use MagicMountain::Action;
use MagicMountain::Service::Market;

# ── Transition table ────────────────────────────────────────────────

has transitions => sub {
    { idle        => [MagicMountain::Action->new(id => 'begin',          ap_cost => 1)],
      negotiating => [MagicMountain::Action->new(id => 'offer',          ap_cost => 0),
                      MagicMountain::Action->new(id => 'send_away',      ap_cost => 0),
                      MagicMountain::Action->new(id => 'accept_counter', ap_cost => 0),
                      MagicMountain::Action->new(id => 'stand_pat',       ap_cost => 0)] }
};

has _activity_type => sub { 'market_visit' };

# ── Rules ownership ─────────────────────────────────────────────────
# Every bazaar economy rule lives in MagicMountain::Service::Market
# (P2.3 split): who shows up, what they pay, and what a sale does to
# the world. This class keeps what an activity owns — phases, AP,
# persistence, and transcript writes. The service computes and returns
# deltas; this class applies them through model APIs.

has rules => sub ($self) {
    MagicMountain::Service::Market->new(
        app      => $self->app,
        factions => $self->content_data->{factions} // [],
    );
};

# ── Construction ──────────────────────────────────────────────────

sub create ($self, %params) {
    $params{type}  //= 'market_visit';
    $params{phase} //= 'idle';
    return $self->SUPER::create(%params);
}

# ═══════════════════════════════════════════════════════════════════════
# HANDLERS
# ═══════════════════════════════════════════════════════════════════════

# ── begin ─────────────────────────────────────────────────────────────

sub begin ($self, $char, %params) {
    $self->check_ap($char, 'begin');

    my $shed_items = $self->app->shed->find(
        sub { $_[0]->{char_id} eq $char->getCol('id') }
    );
    die "no items in shed" unless @$shed_items;

    # Pick faction before event check so customer context is available
    my $faction = $self->rules->weighted_faction($char);

    # Check for random event FIRST — replaces the market visit
    if ($self->app->can('random_events')) {
        my $season = $self->app->can('active_season') ? $self->app->active_season : undef;
        my $fs = $season ? $season->getCol('faction_state') // {} : {};
        my $standing = $char->getCol('standing') // {};
        my $event = $self->app->random_events->draw(
            pool    => 'market_visit',
            trigger => 'begin',
            context => {
                char          => $char,
                standing      => $standing,
                customer      => { faction_id => $faction->{id} },
                faction_state => $fs,
                season        => $season,
            },
        );
        if ($event) {
            my $name = $char->getCol('name') // 'unknown';
            $self->app->log->info(
                sprintf("Market event [%s] %s — %s", $event->{id}, $name, $event->{text})
            );
            $self->_log_event($char, {
                type       => 'random_event',
                event_id   => $event->{id},
                narrative  => sprintf("%s encountered market event %s: %s", $name, $event->{id}, $event->{text}),
            });
            my $detail;
            if ($event->{result}) {
                $detail = $event->{result};
            } elsif (my $resolved = $event->{_resolved_effects}) {
                $detail = $self->app->random_events->describe_effects($resolved, 'market_visit');
            }
            chomp $detail if $detail;
            # No AP consumed — the event replaced the market visit
            $self->delete;
            $char->setCol('pending_activity_id', undef);
            $char->setCol('result', {
                outcome      => 'event_passive',
                icon         => 'NOTICE',
                outcome_text => 'Market Event',
                message      => $event->{text},
                detail       => $detail,
                activity_type => 'market',
            });
            $char->setCol('current_view', 'result');
            $char->save;
            return {
                view => {
                    ok      => 1,
                    result  => 'event_passive',
                    event   => { id => $event->{id}, text => $event->{text} },
                    player  => $self->_player_snapshot($char),
                },
            };
        }
    }

    # ── Loyalty access guarantee ───────────────────────────────────
    my $faction_sales = $char->getCol('faction_sales') // {};
    if ($self->app->config->{market_faction_loyalty}) {
        my ($top_faction, $top_count) = (undef, 0);
        while (my ($fid, $cnt) = each %$faction_sales) {
            ($top_faction, $top_count) = ($fid, $cnt) if $cnt > $top_count;
        }
        if ($top_faction && $top_count >= 2) {
            my $visits_since = $char->getCol('loyalty_visits_since') // 0;
            if ($faction->{id} ne $top_faction && $visits_since >= 3) {
                $faction = $self->rules->faction_by_id($top_faction) // $faction;
                $visits_since = 0;
            } elsif ($faction->{id} eq $top_faction) {
                $visits_since = 0;
            } else {
                $visits_since++;
            }
            $char->setCol('loyalty_visits_since', $visits_since);
            $char->save;
        }
    }
    # ────────────────────────────────────────────────────────────────

    my $sell = $char->getCol('skill_selling') // 0;

    # RNG-order contract (seeded tests depend on it): the budget draw
    # happens BEFORE the portrait draw, matching the pre-split order.
    my $base_budget = $self->rules->roll_base_budget();

    my $portrait_id;
    if (eval { $self->app->customer_portraits; 1 }) {
        my $portraits = $self->app->customer_portraits;
        $portrait_id = @$portraits ? $portraits->[rand @$portraits] : undef;
    }

    # ── Faction climate (dominance) effects — consumed here, applied
    #    as plain numbers by the rules' customer build ──────────────
    my %climate;
    if ($self->app->can('dominance_service') && (my $season = $self->app->active_season)) {
        my $dom = $self->app->dominance_service;
        $climate{climate_biases}     = $dom->buyer_trait_biases($season);
        $climate{budget_delta}       = $dom->budget_delta($season);
        $climate{patience_delta}     = $dom->patience_delta($season);
        $climate{mood_delta}         = $dom->mood_delta($season);
        $climate{dominant_faction_id} = $dom->dominant_faction($season);
    }

    # ── Rival Pressure: consume effects that fire on visit begin ────
    my $pvp = $self->app->can('pvp_service') ? $self->app->pvp_service : undef;
    if ($pvp) {
        my $eff_t = $pvp->consume_target_effects(
            $char->getCol('id'), $faction->{id}, 'on_begin');
        my $eff_a = $pvp->consume_attacker_splashbacks(
            $char->getCol('id'), $faction->{id}, 'on_begin');
        $climate{irritation_floor} = $eff_t->{irritation_floor} // $eff_a->{irritation_floor};
        $climate{budget_ratio} = $eff_t->{budget_ratio} // $eff_a->{budget_ratio} // 1.0;
    }
    # ────────────────────────────────────────────────────────────────

    my $customer = $self->rules->build_customer(
        faction     => $faction,
        char        => $char,
        portrait_id => $portrait_id,
        base_budget => $base_budget,
        %climate,
    );

    $char->setCol('action_points', $char->getCol('action_points') - $self->{_current_action}->ap_cost);
    $self->customer($customer);
    $self->phase('negotiating');
    $self->save;
    $char->setCol('pending_activity_id', $self->getCol('id'));
    $char->save;

    $self->_log_event($char, {
        type         => 'market_visit',
        faction_id   => $faction->{id},
        faction_name => $faction->{name},
        narrative    => sprintf("%s visits the Bazaar. A buyer from %s approaches.",
            $char->getCol('name') // 'unknown', $faction->{name}),
    });

    my $budget_range = ($sell >= 3) ? {
        budget_min => $customer->{soft_budget},
        budget_max => $customer->{absolute_budget},
    } : undef;

    return {
        view => {
            ok       => 1,
            result   => 'negotiating',
            (defined $budget_range ? (budget => $budget_range) : ()),
            customer => {
                faction_id   => $faction->{id},
                faction_name => $faction->{name},
                disposition  => $faction->{disposition} // 'unknown',
            },
            player => $self->_player_snapshot($char),
        },
    };
}

# ── offer ─────────────────────────────────────────────────────────────

sub offer ($self, $char, %params) {
    my $shed_item_id = $params{shed_item_id} or die "shed_item_id is required";
    my $customer     = $self->customer or die "no customer";

    # Clear last_message on new offer
    $customer->{last_message} = undef;
    $customer->{last_sale} = undef;

    # Auto-accept if same item is re-offered with pending counter
    if ($customer->{pending_counter} && $customer->{pending_counter}{item_id} eq $shed_item_id) {
        my $counter_value = $customer->{pending_counter}{value};
        $customer->{pending_counter} = undef;
        $self->customer($customer);
        my $item = $self->_owned_item($char, $shed_item_id);
        return $self->_do_sale($char, $item, $counter_value, 'counter');
    }

    # Clear any pending counter for a different item
    $customer->{pending_counter} = undef;

    my $item = $self->_owned_item($char, $shed_item_id);

    my $intersect = 0;
    for my $behavior (@{ $item->getCol('behaviors') // [] }) {
        if (grep { $_ eq $behavior } @{ $customer->{desired_behaviors} // [] }) {
            $intersect = 1;
            last;
        }
    }

    # ── Banned trait check (dominant faction refuses restricted goods) ──
    if ($self->app->can('dominance_service')) {
        my $banned = $self->rules->banned_trait_match(
            $self->app->active_season, $item->getCol('behaviors') // []);
        if ($banned) {
            my $narrative = sprintf("%s examines the item and shakes their head. 'We do not handle that class of object. Try a less... visible market.'", $customer->{faction_name});
            return {
                view => {
                    ok      => 1,
                    result  => 'refused',
                    reason  => 'banned_trait',
                    message => $narrative,
                    player  => $self->_player_snapshot($char),
                },
            };
        }
    }

    my $decayed = $item->getCol('decayed_value') // $item->getCol('original_value') // 0;
    my $sell    = $char->getCol('skill_selling') // 0;
    my $season  = $self->app->active_season;

    # PvP saturation floors (one-way clamp downward, §17 #13): take the
    # worse of target effect and attacker splashback.
    my $sat_floor = $self->_sale_saturation_floor($char, $customer);
    my $dyn_mult = $season
        ? $self->rules->dynamic_multiplier($season, $customer->{faction_id}, $item->getCol('behaviors') // [], $sat_floor)
        : ($customer->{base_multiplier} // 1.0);

    if ($intersect) {
        my ($match_mult, $premium_pct) = $self->rules->match_pricing(
            $sell, $customer->{climate_trait_biases}, $item->getCol('behaviors') // []);
        $customer->{climate_premium_pct} = $premium_pct;
        my $offer_value = $self->rules->loyalty_bonus(
            $char, $customer->{faction_id}, int($decayed * $dyn_mult * $match_mult));
        my $narrative = $self->_pick_reaction($customer->{faction_id}, 'match',
            item_id => $item->getCol('artifact_id'), value => $offer_value,
        ) // sprintf("%s offers %d scrap for the item. Match!", $customer->{faction_name}, $offer_value);
        $self->_log_event($char, {
            type          => 'offer',
            shed_item_id  => $shed_item_id,
            faction_id    => $customer->{faction_id},
            match         => 1,
            offered_value => $offer_value,
            accepted      => 1,
            narrative     => $narrative,
        });
        return $self->_do_sale($char, $item, $offer_value, 'match');
    }

    # ── Mismatch ────────────────────────────────────────────────────
    my $offer_value = $self->rules->settle_value($decayed, $dyn_mult);

    my $settle_chance = $customer->{settle_chance} // 0.15;
    if (rand() < $settle_chance) {
        $offer_value = $self->rules->loyalty_bonus($char, $customer->{faction_id}, $offer_value);
        my $narrative = $self->_pick_reaction($customer->{faction_id}, 'settle',
            item_id => $item->getCol('artifact_id'), value => $offer_value,
        ) // sprintf("%s shrugs and accepts %d scrap.", $customer->{faction_name}, $offer_value);
        $self->_log_event($char, {
            type          => 'offer',
            shed_item_id  => $shed_item_id,
            faction_id    => $customer->{faction_id},
            match         => 0,
            settle        => 1,
            offered_value => $offer_value,
            accepted      => 1,
            narrative     => $narrative,
        });
        return $self->_do_sale($char, $item, $offer_value, 'settle');
    }

    # ── Counter-offer (haggle) ──────────────────────────────────────
    if ($self->app->can('config') && $self->app->config->{market_counter_offers}) {
        my $standing = $char->getCol('standing') // {};
        my $remaining = ($customer->{absolute_budget} // 999999) - ($customer->{spent_so_far} // 0);
        my $priced = $self->rules->counter_pricing(
            decayed => $decayed, dyn_mult => $dyn_mult,
            sell => $sell, standing_pct => ($standing->{$customer->{faction_id}} // 0),
            remaining => $remaining,
        );
        my $counter_value = $priced->{value};

        # ── Budget exhausted: can't offer a 0-scrap counter ──
        if ($remaining <= 0) {
            return $self->_end_visit_maxed_out($char, $item, $customer,
                narrative => sprintf("%s taps their empty purse. \"That's all I've got for today.\"",
                    $customer->{faction_name}),
                transcript => {
                    type          => 'budget_exhausted',
                    shed_item_id  => $shed_item_id,
                    faction_id    => $customer->{faction_id},
                    remaining     => $remaining,
                    narrative     => undef,   # set below from narrative
                },
            );
        }

        $customer->{pending_counter} = { value => $counter_value, item_id => $shed_item_id };
        $customer->{last_message} = undef;
        $self->customer($customer);
        $self->save;

        my $narrative;
        if ($priced->{was_capped}) {
            my @budget_hints = (
                sprintf("%s counts out %d scrap, eyeing their dwindling purse.", $customer->{faction_name}, $counter_value),
                sprintf("\"I can only offer %d,\" %s says, patting a thin wallet.", $counter_value, $customer->{faction_name}),
                sprintf("%s rummages for coins. \"Best I can do is %d scrap.\"", $customer->{faction_name}, $counter_value),
            );
            $narrative = $budget_hints[int(rand(scalar @budget_hints))];
        } else {
            $narrative = $self->_pick_reaction($customer->{faction_id}, 'counter',
                item_id => $item->getCol('artifact_id'), value => $counter_value,
            ) // sprintf("%s considers your offer. \"How about %d scrap?\"", $customer->{faction_name}, $counter_value);
        }

        my $resolve = $self->rules->resolve_bucket($self->rules->stand_pat_chance($char, $customer));
        $customer->{resolve} = $resolve;

        $self->_log_event($char, {
            type          => 'counter_offer',
            shed_item_id  => $shed_item_id,
            faction_id    => $customer->{faction_id},
            offered_value => $counter_value,
            narrative     => $narrative,
        });

        return {
            view => {
                ok            => 1,
                result        => 'counter_offer',
                counter_value => $counter_value,
                irritation    => $customer->{irritation},
                resolve       => $resolve,
                message       => $narrative,
                player        => $self->_player_snapshot($char),
            },
        };
    }

    # ── No counter-offers: irritation path ──────────────────────────
    if ($customer->{loyalty_free_mismatches} && $customer->{loyalty_free_mismatches} > 0) {
        $customer->{loyalty_free_mismatches}--;
    } else {
        $customer->{irritation} += $self->rules->mismatch_irritation_gain($sell);
    }

    if ($customer->{irritation} >= $customer->{irritation_threshold}) {
        return $self->_storm_off($char, $item, $customer,
            offer_value => $offer_value, match => 0,
            transcript_type => 'offer',
            shed_item_id    => $shed_item_id,
        );
    }

    my $narrative = $self->_pick_reaction($customer->{faction_id}, 'mismatch',
        item_id => $item->getCol('artifact_id'), value => $offer_value,
    ) // sprintf("%s frowns but gestures for you to try another item.", $customer->{faction_name});
    $self->_log_event($char, {
        type          => 'offer',
        shed_item_id  => $shed_item_id,
        faction_id    => $customer->{faction_id},
        match         => 0,
        offered_value => $offer_value,
        accepted      => 0,
        irritation    => $customer->{irritation},
        narrative     => $narrative,
    });
    $customer->{last_message} = $narrative;
    $self->customer($customer);
    $self->save;
    return {
        view => {
            ok        => 1,
            result    => 'no_match',
            irritation => $customer->{irritation},
            message   => $narrative,
            player    => $self->_player_snapshot($char),
        },
    };
}

# ── accept_counter ────────────────────────────────────────────────────

sub accept_counter ($self, $char, %params) {
    my $customer = $self->customer or die "no customer";
    my $pc       = $customer->{pending_counter} or die "no pending counter";

    my $item = $self->_owned_item($char, $pc->{item_id});

    my $counter_value = $pc->{value};
    $customer->{pending_counter} = undef;
    $self->customer($customer);

    $self->_log_event($char, {
        type          => 'accept_counter',
        shed_item_id  => $pc->{item_id},
        faction_id    => $customer->{faction_id},
        offered_value => $counter_value,
        accepted      => 1,
        narrative     => sprintf("You accept %d scrap from %s.", $counter_value, $customer->{faction_name}),
    });

    return $self->_do_sale($char, $item, $counter_value, 'counter');
}

# ── stand_pat ─────────────────────────────────────────────────────────

sub stand_pat ($self, $char, %params) {
    my $customer = $self->customer or die "no customer";
    my $pc       = $customer->{pending_counter} or die "no pending counter";

    my $item = $self->_owned_item($char, $pc->{item_id});

    my $decayed   = $item->getCol('decayed_value') // $item->getCol('original_value') // 0;
    my $season    = $self->app->active_season;
    my $sat_floor = $self->_sale_saturation_floor($char, $customer);
    my $dyn_mult  = $season
        ? $self->rules->dynamic_multiplier($season, $customer->{faction_id}, $item->getCol('behaviors') // [], $sat_floor)
        : ($customer->{base_multiplier} // 1.0);
    my $stand_price = $self->rules->stand_price($decayed, $dyn_mult);

    my $chance = $self->rules->stand_pat_chance($char, $customer);

    if (rand() < $chance) {
        $customer->{pending_counter} = undef;
        $customer->{last_message} = sprintf("%s relents and accepts your price of %d scrap.",
            $customer->{faction_name}, $stand_price);
        $self->customer($customer);
        $self->save;

        $self->_log_event($char, {
            type          => 'stand_pat',
            shed_item_id  => $pc->{item_id},
            faction_id    => $customer->{faction_id},
            offered_value => $stand_price,
            accepted      => 1,
            narrative     => sprintf("%s holds firm for %d scrap from %s — customer accepts.",
                $char->getCol('name'), $stand_price, $customer->{faction_name}),
        });

        return $self->_do_sale($char, $item, $stand_price, 'stand_pat');
    }

    $customer->{irritation} += 1.5;
    $customer->{pending_counter} = $pc;
    $customer->{last_message} = sprintf("%s refuses your demand and looks annoyed.",
        $customer->{faction_name});

    if ($customer->{irritation} >= $customer->{irritation_threshold}) {
        return $self->_storm_off($char, $item, $customer,
            offer_value => $stand_price, match => 0,
            transcript_type => 'stand_pat',
            shed_item_id    => $pc->{item_id},
        );
    }

    $self->customer($customer);
    $self->save;

    $self->_log_event($char, {
        type          => 'stand_pat_fail',
        shed_item_id  => $pc->{item_id},
        faction_id    => $customer->{faction_id},
        offered_value => $stand_price,
        accepted      => 0,
        irritation    => $customer->{irritation},
        narrative     => sprintf("%s refuses stand-pat demand for %d scrap from %s.",
            $char->getCol('name'), $stand_price, $customer->{faction_name}),
    });

    return {
        view => {
            ok        => 1,
            result    => 'stand_pat_refused',
            irritation => $customer->{irritation},
            message   => $customer->{last_message},
            player    => $self->_player_snapshot($char),
        },
    };
}

# ── send_away ─────────────────────────────────────────────────────────

sub send_away ($self, $char, %params) {
    my $faction_id = $self->customer->{faction_id};
    if ($faction_id) {
        my $snubs = $char->getCol('faction_snubs') // {};
        $snubs->{$faction_id}++;
        $char->setCol('faction_snubs', $snubs);
    }

    my $spent = $self->customer->{spent_so_far} // 0;
    if ($spent == 0) {
        my $ap  = $char->getCol('action_points') // 0;
        my $max = $char->getCol('action_points_max')
            // $self->app->config->{default_action_points};
        $char->setCol('action_points', ($ap + 1) < $max ? ($ap + 1) : $max);
    }

    my $season = $self->app->active_season;
    if ($season && $faction_id) {
        my $day = $season->getCol('day') // 0;
        my $snub_day = $char->getCol('snub_day') // 0;
        if ($day != $snub_day) {
            $char->setCol('snub_day', $day);
            my $fs = $season->getCol('faction_state') // {};
            for my $fid (keys %$fs) {
                next if $fid eq $faction_id;
                $fs->{$fid}->{influence} = ($fs->{$fid}->{influence} // 0) + 1;
            }
            $season->setCol('faction_state', $fs);
            $season->save;
            $self->_log_event($char, {
                type        => 'influence_snub',
                faction_id  => $faction_id,
                narrative   => sprintf("%s snubbed %s — all other factions gain +1 influence.",
                    $char->getCol('name') // 'unknown', $self->customer->{faction_name} // $faction_id),
            });
        }
    }

    $char->setCol('result', {
        outcome      => 'sent_away',
        icon         => 'WAIT',
        outcome_text => 'No Sale',
        message      => 'You send the customer away.',
    });
    $char->setCol('current_view', 'result');

    $self->_log_event($char, {
        type        => 'send_away',
        narrative   => sprintf("%s sends the customer away.", $char->getCol('name') // 'unknown'),
    });

    $self->_close_visit($char);

    return {
        view => {
            ok      => 1,
            result  => 'sent_away',
            message => 'You send the customer away.',
            player  => $self->_player_snapshot($char),
        },
    };
}

# ═══════════════════════════════════════════════════════════════════════
# INTERNAL OUTCOMES
# ═══════════════════════════════════════════════════════════════════════

# Public read-side helper (Controller::Market uses it for the pressure
# meter). The rule lives in Service::Market.
sub budget_pressure_state ($self, $customer) {
    return $self->rules->budget_pressure_state($customer);
}

# Public read-side view rules for Controller::Market (portrait mood,
# faction icon, budget reveal). The rules live in Service::Market; the
# controller computes URLs and decides transport.
sub portrait_mood      ($self, $customer) { return $self->rules->portrait_mood($customer) }
sub faction_icon_url   ($self, $factions, $faction_id, $image_base) {
    return $self->rules->faction_icon_url($factions, $faction_id, $image_base);
}
sub budget_reveal      ($self, $customer, $sell) { return $self->rules->budget_reveal($customer, $sell) }

# Keep the old private names as thin delegations — tests and any
# in-tree caller keep working; the rule itself lives in the service.
sub _dynamic_multiplier ($self, @args) { return $self->rules->dynamic_multiplier(@args) }
sub _apply_loyalty_bonus ($self, @args) { return $self->rules->loyalty_bonus(@args) }
sub _faction_by_id ($self, @args) { return $self->rules->faction_by_id(@args) }
sub _pick_behaviors ($self, @args) { return $self->rules->pick_behaviors(@args) }
sub _stand_pat_chance ($self, @args) { return $self->rules->stand_pat_chance(@args) }
sub _resolve_bucket ($self, @args) { return $self->rules->resolve_bucket(@args) }

# ── Shared outcome helpers ───────────────────────────────────────────

# Fetch a shed item and verify it belongs to this character.
sub _owned_item ($self, $char, $shed_item_id) {
    my $item = $self->app->shed->get($shed_item_id);
    die "shed item not found" unless $item;
    die "shed item belongs to another character"
        unless $item->getCol('char_id') eq $char->getCol('id');
    return $item;
}

# PvP saturation floor for a sale: the worse (lower) of the target
# effect and the attacker splashback — one-way clamp downward (§17 #13).
sub _sale_saturation_floor ($self, $char, $customer) {
    my $pvp = $self->app->can('pvp_service') ? $self->app->pvp_service : undef;
    return unless $pvp;
    my $eff = $pvp->consume_target_effects(
        $char->getCol('id'), $customer->{faction_id}, 'on_sale');
    my $spl = $pvp->consume_attacker_splashbacks(
        $char->getCol('id'), $customer->{faction_id}, 'on_sale');
    my $sat_floor = ($eff->{saturation_floor} // 1.0);
    my $s = $spl->{saturation_floor} // 1.0;
    $sat_floor = $s if $s < $sat_floor;
    return $sat_floor;
}

# Close out the visit: wipe pending FK, drop the activity row.
sub _close_visit ($self, $char) {
    $self->phase('idle');
    $self->customer(undef);
    $self->delete;
    $char->setCol('pending_activity_id', undef);
    $char->save;
}

# The customer storms off: patience threshold breached. Shared by the
# offer mismatch path and the stand-pat refusal path.
sub _storm_off ($self, $char, $item, $customer, %params) {
    my $narrative = $self->_pick_reaction($customer->{faction_id}, 'storm_off',
        item_id => $item->getCol('artifact_id'), value => $params{offer_value},
    ) // sprintf("%s storms off in frustration.", $customer->{faction_name});

    $self->_log_event($char, {
        type          => $params{transcript_type},
        shed_item_id  => $params{shed_item_id},
        faction_id    => $customer->{faction_id},
        match         => $params{match},
        offered_value => $params{offer_value},
        accepted      => 0,
        irritation    => $customer->{irritation},
        narrative     => $narrative,
    });

    $char->setCol('result', {
        outcome      => 'customer_left',
        icon         => 'ALERT',
        outcome_text => 'Customer Stormed Off',
        message      => $narrative,
        item_name    => $item->getCol('artifact_id'),
    });
    $char->setCol('current_view', 'result');
    $self->_close_visit($char);

    return {
        view => {
            ok      => 1,
            result  => 'customer_left',
            message => $narrative,
            player  => $self->_player_snapshot($char),
        },
    };
}

# Budget exhausted mid-negotiation (no scrap left in the customer's
# purse): record the maxed-out result and close the visit.
sub _end_visit_maxed_out ($self, $char, $item, $customer, %params) {
    my $narrative = $params{narrative};

    $char->setCol('result', {
        outcome      => 'maxed_out',
        icon         => 'STAR',
        outcome_text => 'Sale Maxed Out!',
        total        => $customer->{spent_so_far},
        message      => sprintf('Congratulations! The customer spent %d scrap in total!', $customer->{spent_so_far}),
    });
    $char->setCol('current_view', 'result');
    $self->_close_visit($char);

    $self->_log_event($char, {
        %{ $params{transcript} },
        narrative => $narrative,
    });

    return {
        view => {
            ok      => 1,
            result  => 'maxed_out',
            message => $narrative,
            player  => $self->_player_snapshot($char),
        },
    };
}

# ── The settlement ───────────────────────────────────────────────────
# One sale, one settlement brain: Service::Market::settle_sale computes
# every consequence (bonus, standing delta, faction-state delta); this
# method applies them through the model APIs and owns persistence and
# transcript writes. The former two near-parallel ~120-line paths
# (maxed-out / normal) are gone — the branches below differ only in
# their view shapes, which the handlers and templates consume.

sub _do_sale ($self, $char, $item, $value, $sale_type) {
    my $customer = $self->customer;

    my $sales_before = ($char->getCol('faction_sales') // {})->{ $customer->{faction_id} } // 0;
    my $s = $self->rules->settle_sale(
        customer     => $customer,
        value        => $value,
        sale_type    => $sale_type,
        has_evolved  => $item->getCol('has_evolved') ? 1 : 0,
        behaviors    => $item->getCol('behaviors') // [],
        sales_before => $sales_before,
    );

    # ── Over the absolute budget: refused ───────────────────────────
    if ($s->{outcome} eq 'over_budget') {
        $customer->{irritation} += $s->{irritation_gain};

        my $narrative = $self->_pick_reaction($customer->{faction_id}, 'over_absolute',
            item_id => $item->getCol('artifact_id'), value => $value,
        ) // sprintf("The buyer shakes their head. 'I don't have that much scrap.'");

        $customer->{last_message} = $narrative;
        $self->customer($customer);
        $self->save;

        $self->_log_event($char, {
            type          => 'over_budget',
            shed_item_id  => $item->getCol('id'),
            faction_id    => $customer->{faction_id},
            offered_value => $value,
            irritation    => $customer->{irritation},
            narrative     => $narrative,
        });

        return {
            view => {
                ok      => 1,
                result  => 'over_budget',
                irritation => $customer->{irritation},
                message => $narrative,
                player  => $self->_player_snapshot($char),
            },
        };
    }

    # ── Apply the settlement: character, season, shed, disposition ──
    $customer->{spent_so_far} = $s->{spent_so_far};

    $char->setCol('scrap', $char->getCol('scrap') + $s->{value_awarded});
    $char->setCol('score', $char->getCol('score') + $s->{value_awarded});

    my $fid = $customer->{faction_id};
    my $sales    = $char->getCol('faction_sales') // {};
    my $standing = $char->getCol('standing') // {};
    $sales->{$fid} = $s->{sales_after};
    $standing->{$fid} = ($standing->{$fid} // 0) + $s->{standing_delta};
    $char->setCol('faction_sales', $sales);
    $char->setCol('standing', $standing);

    my $snubs = $char->getCol('faction_snubs') // {};
    delete $snubs->{$fid};
    $char->setCol('faction_snubs', $snubs);

    my $season = $self->app->active_season;
    if ($season) {
        $self->_apply_faction_state($season, $fid, $customer, $s->{faction_state});
    }

    $self->app->shed->delete($item->getCol('id'));
    $self->_record_disposition($char, $item, $s->{value_awarded}, $s->{standing_delta}, $fid) if $season;

    my $maxed = $s->{outcome} eq 'maxed_out';

    if ($maxed) {
        $customer->{last_message} = undef;
        $customer->{last_sale} = {
            value               => $value,
            sale_type           => $sale_type,
            precision_bonus     => 0,
            maxed_bonus         => $s->{bonus},
            total               => $s->{spent_so_far},
            climate_premium_pct => $customer->{climate_premium_pct} || 0,
        };

        $char->setCol('result', {
            outcome      => 'maxed_out',
            icon         => 'STAR',
            outcome_text => 'Sale Maxed Out!',
            item_name    => $item->getCol('artifact_id'),
            value        => $value,
            bonus        => $s->{bonus},
            total        => $s->{spent_so_far},
            message      => sprintf('Congratulations! You maxed out this sale! Total: %d scrap (+%d bonus).',
                $s->{spent_so_far}, $s->{bonus}),
        });
        $char->setCol('current_view', 'result');
        $self->customer($customer);
        $self->delete;
        $char->setCol('pending_activity_id', undef);
        $char->save;

        $self->_log_event($char, {
            type          => 'sale_maxed',
            shed_item_id  => $item->getCol('id'),
            faction_id    => $customer->{faction_id},
            value         => $value,
            sale_type     => $sale_type,
            spent_so_far  => $customer->{spent_so_far},
            soft_budget   => $customer->{soft_budget},
            maxed_bonus   => $s->{bonus},
            narrative     => sprintf("Sale maxed out! Sold to %s for %d scrap (%d total, +%d bonus).",
                $customer->{faction_name}, $value, $s->{spent_so_far}, $s->{bonus}),
        });

        return {
            view => {
                ok                  => 1,
                result              => 'maxed_out',
                value               => $value,
                bonus               => $s->{bonus},
                total               => $s->{spent_so_far},
                sale_type           => $sale_type,
                sold_item_id        => $item->getCol('id'),
                climate_premium_pct => $customer->{climate_premium_pct} || 0,
                player              => $self->_player_snapshot($char),
            },
        };
    }

    # ── Normal sale: irritation, mood, multi-item continuation ──────
    $customer->{irritation} += $s->{irritation_gain};

    my $pressure  = $s->{pressure};
    my $mood_text = $self->_pick_reaction($customer->{faction_id}, $pressure->{state},
        value => $value, item_id => $item->getCol('artifact_id'),
    );

    my $bonus_msg = $s->{bonus} ? sprintf(" Precision hit: +%d bonus scrap!", $s->{bonus}) : '';

    $self->_log_event($char, {
        type          => 'sale',
        shed_item_id  => $item->getCol('id'),
        faction_id    => $customer->{faction_id},
        value         => $s->{value_awarded},
        sale_type     => $sale_type,
        spent_so_far  => $customer->{spent_so_far},
        soft_budget   => $customer->{soft_budget},
        over_budget   => $s->{over_soft},
        precision_bonus => $s->{precision},
        narrative     => sprintf("Sale complete: sold to %s for %d scrap.%s",
            $customer->{faction_name}, $s->{value_awarded}, $bonus_msg),
    });

    $self->customer($customer);

    # ── Multi-item: stay in negotiating phase if items remain ────
    my $has_multi = $self->app->can('config') && $self->app->config->{market_multi_item};
    if ($has_multi) {
        my $remaining = $self->app->shed->find(sub { $_[0]->{char_id} eq $char->getCol('id') });
        if (@$remaining) {
            $customer->{pending_counter} = undef;
            $customer->{last_message} = $mood_text;
            $customer->{last_sale} = {
                value               => $s->{value_awarded},
                sale_type           => $sale_type,
                precision_bonus     => $s->{bonus},
                pressure_state      => $pressure->{state},
                climate_premium_pct => $customer->{climate_premium_pct} || 0,
            };
            $self->customer($customer);
            $self->save;
            $char->setCol('pending_activity_id', $self->getCol('id'));
            $char->save;
            return {
                view => {
                    ok                  => 1,
                    result              => 'sold_more',
                    value               => $s->{value_awarded},
                    sale_type           => $sale_type,
                    sold_item_id        => $item->getCol('id'),
                    pressure_state      => $pressure->{state},
                    precision_bonus     => $s->{bonus},
                    climate_premium_pct => $customer->{climate_premium_pct} || 0,
                    irritation      => $customer->{irritation},
                    message         => $mood_text,
                    player          => $self->_player_snapshot($char),
                },
            };
        }
    }

    # ── End visit (single-item mode or no items left) ─────────────
    $char->setCol('result', {
        outcome      => 'sold',
        icon         => 'SCRAP',
        outcome_text => 'Sold!',
        value        => $s->{value_awarded},
        message      => sprintf('Sold to %s for %d scrap.', $customer->{faction_name}, $s->{value_awarded}),
        item_name    => $item->getCol('artifact_id'),
    });
    $char->setCol('current_view', 'result');
    $self->delete;
    $char->setCol('pending_activity_id', undef);
    $char->save;

    return {
        view => {
            ok                  => 1,
            result              => 'sold',
            value               => $s->{value_awarded},
            sale_type           => $sale_type,
            sold_item_id        => $item->getCol('id'),
            pressure_state      => $pressure->{state},
            precision_bonus     => $s->{bonus},
            climate_premium_pct => $customer->{climate_premium_pct} || 0,
            player          => $self->_player_snapshot($char),
        },
    };
}

# Apply the settlement's faction-state delta to the season row. The
# caller owns the save (model API boundary).
sub _apply_faction_state ($self, $season, $fid, $customer, $delta) {
    my $fs = $season->getCol('faction_state') // {};
    $fs->{$fid}->{name}                //= $customer->{faction_name};
    $fs->{$fid}->{influence}            = ($fs->{$fid}->{influence} // 0) + $delta->{influence_add};
    $fs->{$fid}->{artifacts_received}   = ($fs->{$fid}->{artifacts_received} // 0) + $delta->{artifacts_add};
    $fs->{$fid}->{daily_intake}         = ($fs->{$fid}->{daily_intake} // 0) + $delta->{daily_intake_add};
    $fs->{$fid}->{days_since_purchase}  = $delta->{days_since_purchase};
    my $intake = $fs->{$fid}->{intake_by_trait} //= {};
    for my $t (keys %{ $delta->{intake_by_trait_add} }) {
        $intake->{$t} = ($intake->{$t} // 0) + $delta->{intake_by_trait_add}{$t};
    }
    $season->setCol('faction_state', $fs);
}

sub _record_disposition ($self, $char, $item, $value, $delta, $fid) {
    my $season = $self->app->active_season or return;
    my $rec = $self->app->disposition->create(
        season_id       => $season->getCol('id'),
        player_id       => $char->getCol('account_id'),
        faction_id      => $fid,
        season_day      => $season->getCol('day'),
        value_awarded   => $value,
        artifact_snapshot => {
            artifact_id    => $item->getCol('artifact_id'),
            original_value => $item->getCol('original_value'),
            decayed_value  => $item->getCol('decayed_value'),
            condition      => $item->getCol('condition'),
            days_in_shed   => $item->getCol('days_in_shed'),
            instability    => $item->getCol('instability'),
            stage          => $item->getCol('stage'),
            push_count     => $item->getCol('push_count'),
            has_evolved    => $item->getCol('has_evolved'),
            behaviors      => $item->getCol('behaviors'),
        },
        standing_delta  => $delta,
        influence_delta => $value,
        narrative_hooks => {},
    );
    $rec->save;
}

# Narrative reactions read the app's flavor content; the pick rule is
# presentation-adjacent, so it stays with the activity that writes the
# transcript around it.
sub _pick_reaction ($self, $faction_id, $outcome, %params) {
    my $reactions = $self->app->negotiation_reactions // {};
    my $msgs = $reactions->{$faction_id}{$outcome} or return;
    my $text = $msgs->[ int(rand(scalar @$msgs)) ] or return;
    $text =~ s!\{(\w+)\}!$params{$1} // "{$1}"!ge;
    return $text;
}

sub _player_snapshot ($self, $char) {
    return {
        action_points => $char->getCol('action_points'),
        scrap         => $char->getCol('scrap'),
        score         => $char->getCol('score'),
    };
}

1;