"""Small experimental WearThis pairwise-ranking architectures (no runtime rules)."""
from __future__ import annotations

import torch
from torch import nn
from torch.nn import functional as F

ARMS = ("metadata_linear", "metadata_relational", "marqo_relational", "hybrid_relational")


def _masked_mean(x, mask, axis):
    return (x * mask.unsqueeze(-1)).sum(axis) / mask.sum(axis, keepdim=True).clamp_min(1.0)


class OutfitRanker(nn.Module):
    """One outfit -> [overall, ... optional fashion dimension utilities].

    Missing metadata is encoded by the contracted feature masks. Unknown visual
    features are zero-filled, so a separate observed visual bit is appended only
    to arms that consume visual data. A linear baseline uses no pair interactions.
    A/B share all parameters and contextual inputs; supervision is never passed in.
    """

    def __init__(
        self, arm: str, *, metadata_width: int, context_width: int,
        relation_width: int, output_width: int = 13, visual_width: int = 768,
        role_indices: tuple[int, ...] = (), hidden: int = 24,
        ignored_metadata_indices: tuple[int, ...] = (),
    ):
        super().__init__()
        if arm not in ARMS:
            raise ValueError(f"Unknown model variant {arm!r}")
        self.arm = arm
        self.visual_width = visual_width
        self.metadata_width = metadata_width
        self.context_width = context_width
        self.relation_width = relation_width
        self.output_width = output_width
        self.hidden = hidden
        self.role_indices = tuple(role_indices)
        if any(not 0 <= j < metadata_width for j in self.role_indices):
            raise ValueError("Invalid role feature index")
        self.ignored_metadata_indices = tuple(sorted(set(ignored_metadata_indices)))
        if any(not 0 <= j < metadata_width for j in self.ignored_metadata_indices):
            raise ValueError("Invalid ignored metadata feature index")
        keep = torch.ones(metadata_width)
        if self.ignored_metadata_indices:
            keep[list(self.ignored_metadata_indices)] = 0
        self.register_buffer("metadata_keep", keep, persistent=False)
        self.uses_visual = arm in ("marqo_relational", "hybrid_relational")
        self.uses_metadata = arm != "marqo_relational"
        self.relational = arm != "metadata_linear"

        if not self.relational:
            # Interactions with the brief, without a hidden relational network.
            self.context_gate = nn.Linear(context_width, 8, bias=False)
            self.metadata_gate = nn.Linear(metadata_width, 8, bias=False)
            self.head = nn.Linear(metadata_width + context_width + 9, output_width)
            return

        per_item = metadata_width if self.uses_metadata else len(self.role_indices)
        if self.uses_visual:
            self.visual_projection = nn.Linear(visual_width, hidden, bias=False)
            per_item += hidden + 1
        self.item_projection = nn.Sequential(
            nn.Linear(per_item, hidden), nn.LayerNorm(hidden), nn.GELU(),
        )
        self.set_projection = nn.Sequential(
            nn.Linear(hidden * 3 + context_width + 1 + (relation_width if self.uses_metadata else 0), hidden),
            nn.GELU(), nn.Dropout(.10),
        )
        self.context_gate = nn.Linear(context_width, hidden, bias=False)
        self.head = nn.Linear(hidden, output_width)

    def specification(self) -> dict:
        return {
            "arm": self.arm, "metadata_width": self.metadata_width,
            "context_width": self.context_width, "relation_width": self.relation_width,
            "output_width": self.output_width, "visual_width": self.visual_width,
            "role_indices": list(self.role_indices), "hidden": self.hidden,
            "ignored_metadata_indices": list(self.ignored_metadata_indices),
        }

    def forward(self, visual, metadata, mask, context, relation, visual_present=None):
        if self.ignored_metadata_indices:
            metadata = metadata * self.metadata_keep.to(metadata.dtype)
        mask = mask.to(metadata.dtype)
        count = mask.sum(1, keepdim=True)
        if not self.relational:
            summary = _masked_mean(metadata, mask, 1)
            interact = self.metadata_gate(summary) * self.context_gate(context)
            return self.head(torch.cat((summary, context, interact, count / 10), 1))

        if self.uses_metadata:
            token = metadata
        elif self.role_indices:
            token = torch.cat(tuple(metadata[:, :, j:j + 1] for j in self.role_indices), dim=-1)
        else:
            token = metadata[:, :, :0]
        if self.uses_visual:
            # Contracted visual vectors are L2-normalized. Scaling prevents the
            # 768D block from disappearing numerically beside binary features.
            alive = (((visual * visual).sum(-1, keepdim=True) > 0).to(visual.dtype)
                     if visual_present is None else visual_present.unsqueeze(-1).to(visual.dtype))
            pv = self.visual_projection(visual * alive * (self.visual_width ** .5))
            token = torch.cat((token, pv, alive), -1)

        items = self.item_projection(token)
        pooled = _masked_mean(items, mask, 1)
        peak = (items + (1 - mask.unsqueeze(-1)) * -10000).max(1).values
        peak = torch.where(count > 0, peak, torch.zeros_like(peak))

        # Sum of distinct symmetric products computed without constructing an
        # N×S×S×H tensor. Projected role inputs let the interaction distinguish
        # top-shoe from top-top, yet ordering inside the same role stays stable.
        masked = items * mask.unsqueeze(-1)
        ss = masked.sum(1)
        cross = (ss.square() - masked.square().sum(1)) / (count * (count - 1)).clamp_min(1.0)
        parts = [pooled, peak, cross, context, count / 10]
        if self.uses_metadata:
            parts.append(relation)
        h = self.set_projection(torch.cat(parts, 1))
        h = h * (1 + self.context_gate(context).tanh())
        return self.head(h)


def preference_objective(
    scores_a, scores_b, targets, observed, *, auxiliary_weight: float = .30,
    weights=None,
):
    """Normalized per-head soft BCE, with independent masks and tie target .5.

    Absent values have zero derivative; an unknown annotation must not be encoded
    as tie, neutral, failed or correct. Explicit ties are supervised separately.
    """
    diff = scores_a - scores_b
    observed = observed.to(diff.dtype)
    weights = observed if weights is None else weights.to(diff.dtype) * observed
    safe = torch.where(observed > 0, targets.to(diff.dtype), torch.full_like(diff, .5))
    individual = F.binary_cross_entropy_with_logits(diff, safe, reduction="none")
    mass = weights.sum(0)
    coverage = observed.sum(0)
    by_head = (individual * weights).sum(0) / mass.clamp_min(1e-8)
    active = (mass[1:] > 0).to(diff.dtype)
    auxiliary = (by_head[1:] * active).sum() / active.sum().clamp_min(1.0)
    overall = by_head[0]
    return overall + auxiliary_weight * auxiliary, by_head, coverage
