// Data used by the "Reset test accounts" action.
const day = (offset) => {
  const d = new Date();
  d.setHours(0, 0, 0, 0);
  d.setDate(d.getDate() + offset);
  return d;
};

export const testAccounts = () => [
  {
    email: 'abdelnourbentaieb+1@gmail.com', name: 'Test One', nickname: 'One', dateOfBirth: '2002-01-01',
    wishes: [
      { title: 'Headphones', category: '📱 Tech & Gadgets', price: 250, hint: 'You wear them, and they make noise.' },
      { title: 'Chocolate', category: '🍫 Food & Treats', price: 12.5, hint: 'Sweet and brown.' },
      { title: 'Football', category: '🏋️ Sports & Fitness', price: 60, hint: 'Round, and you kick it.' },
      { title: 'Watch (unlocked by date)', category: '👜 Bags & Accessories', price: 180, currency: 'EUR', hint: 'It tells the time.', visibility: 'onDate', unlockAt: day(-1) },
      { title: 'Book (locked by date)', category: '📚 Books & Hobbies', price: 30, hint: 'It has pages.', visibility: 'onDate', unlockAt: day(7) },
      { title: 'Perfume (locked manually)', category: '💄 Beauty & Fragrance', price: 90, hint: 'It smells good.', visibility: 'manual' },
    ],
  },
  {
    email: 'abdelnourbentaieb+2@gmail.com', name: 'Test Two', nickname: 'Two', dateOfBirth: '2002-02-02',
    wishes: [
      { title: 'Guitar', category: '🎮 Gaming & Entertainment', price: 400, hint: 'It has six strings.' },
      { title: 'Coffee mug', category: '🏠 Home & Living', price: 15, currency: 'USD', hint: 'You drink from it in the morning.' },
      { title: 'Scarf', category: '👗 Fashion & Clothing', price: 0, hint: 'It keeps your neck warm.' },
      { title: 'Camera (locked manually)', category: '📱 Tech & Gadgets', price: 900, hint: 'It takes pictures.', visibility: 'manual' },
    ],
  },
];
