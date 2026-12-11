"""Small set encoder for completion, layer ordering, and styling from metadata."""
import torch
from torch import nn
from torch.nn import functional as F

from prepare import OCCASIONS, ROLES, SEASONS, STYLES, TECHNIQUES, VOCABULARY

CONTEXT_WIDTH = len(SEASONS) + len(STYLES) + len(OCCASIONS)


class MetadataStylist(nn.Module):
    def __init__(self, width=48):
        super().__init__()
        self.tokens = nn.Embedding(VOCABULARY, 24, padding_idx=0)
        self.item = nn.Sequential(nn.Linear(24, width), nn.LayerNorm(width), nn.GELU(),
                                  nn.Linear(width, width))
        self.role = nn.Embedding(len(ROLES), 12)
        self.query = nn.Sequential(nn.Linear(width + 12 + CONTEXT_WIDTH, width), nn.LayerNorm(width),
                                   nn.GELU(), nn.Linear(width, width))
        self.layer = nn.Sequential(nn.Linear(width * 3, width), nn.GELU(), nn.Linear(width, 1))
        self.wearing = nn.Sequential(nn.Linear(width * 2 + CONTEXT_WIDTH, width), nn.GELU(),
                                     nn.Linear(width, len(TECHNIQUES)))
        self.context = nn.Linear(width, CONTEXT_WIDTH)

    def products(self, tokens):
        vectors = self.tokens(tokens)
        lengths = tokens.ne(0).sum(-1, keepdim=True).clamp_min(1)
        return self.item(vectors.sum(-2) / lengths)

    @staticmethod
    def aggregate(items, present):
        return (items * present.unsqueeze(-1)).sum(-2) / present.sum(-1, keepdim=True).clamp_min(1)

    def retrieval_query(self, outfits, present, target_role, context):
        pooled = self.aggregate(outfits, present)
        combined = torch.cat((pooled, self.role(target_role), context), dim=-1)
        return F.normalize(self.query(combined), dim=-1)

    def compare_layers(self, inside, outside):
        return (self.layer(torch.cat((inside, outside, outside - inside), dim=-1))
                - self.layer(torch.cat((outside, inside, inside - outside), dim=-1))).squeeze(-1)
