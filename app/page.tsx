"use client";

import { useState } from "react";

// Sample data. Replace with your Supabase queries.
const categories = ["All", "Electronics", "Clothing", "Cars", "Services", "Other"];
const towns = ["All Namibia", "Windhoek", "Swakopmund", "Walvis Bay", "Oshakati", "Rundu", "Grootfontein"];
const listings = [
  { id: 1, title: "iPhone 13, 128GB", category: "Electronics", town: "Windhoek", price: "N$ 7,500", tags: "apple phone used" },
  { id: 2, title: "Nike running shoes, size 9", category: "Clothing", town: "Swakopmund", price: "N$ 950", tags: "men trainers sneakers new" },
  { id: 3, title: "Toyota Hilux 2.4, 2019", category: "Cars", town: "Oshakati", price: "N$ 320,000", tags: "bakkie pickup used" },
  { id: 4, title: "Plumbing and geyser repairs", category: "Services", town: "Grootfontein", price: "Request a quote", tags: "plumber" },
];

export default function Home() {
  const [query, setQuery] = useState("");
  const [town, setTown] = useState(towns[0]);
  const [category, setCategory] = useState(categories[0]);

  const words = query.toLowerCase().split(/\s+/).filter(Boolean);
  const results = listings.filter((item) => {
    const text = `${item.title} ${item.category} ${item.tags}`.toLowerCase();
    return (
      (category === "All" || item.category === category) &&
      (town === towns[0] || item.town === town) &&
      words.every((w) => text.includes(w))
    );
  });

  return (
    <>
      <header className="bar">
        <a href="/" className="logo">Namkuku</a>
        <nav>
          <a href="/login">Log in</a>
          <a href="/sell" className="btn">Sell</a>
        </nav>
      </header>

      <main>
        <section className="hero">
          <h1>Find it in Namibia</h1>
          <p>Products and services from sellers near you.</p>
          <div className="search" role="search">
            <input
              type="search"
              value={query}
              onChange={(e) => setQuery(e.target.value)}
              placeholder="Try “Nike trainers”"
              aria-label="Search listings"
            />
            <select value={town} onChange={(e) => setTown(e.target.value)} aria-label="Town">
              {towns.map((t) => <option key={t}>{t}</option>)}
            </select>
          </div>
          <a href="/assistant" className="assistant">Not sure what you need? Ask the shopping assistant</a>
        </section>

        <div className="chips" aria-label="Categories">
          {categories.map((c) => (
            <button key={c} aria-pressed={c === category} onClick={() => setCategory(c)}>{c}</button>
          ))}
        </div>

        <section aria-live="polite">
          <h2>{category === "All" ? "Latest listings" : category}</h2>
          {results.length === 0 ? (
            <p className="empty">No listings match yet. Try another town or a shorter search.</p>
          ) : (
            <ul className="grid">
              {results.map((item) => (
                <li key={item.id}>
                  <a href={`/listing/${item.id}`}>
                    <span className="photo" aria-hidden="true">{item.category}</span>
                    <strong>{item.price}</strong>
                    <span>{item.title}</span>
                    <small>{item.town}</small>
                  </a>
                </li>
              ))}
            </ul>
          )}
        </section>

        <section className="sell">
          <h2>Have something to sell?</h2>
          <p>Pick a category and answer only the questions that fit it.</p>
          <a href="/sell" className="btn">List an item or service</a>
        </section>
      </main>
    </>
  );
}
